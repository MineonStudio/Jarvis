import Darwin
import Foundation
import Observation

struct HomeSystemSnapshot: Sendable {
    var cpu: Double?
    var gpu: Double?
    var memoryUsed: UInt64?
    var memoryTotal: UInt64 = ProcessInfo.processInfo.physicalMemory
    var upload: Double?
    var download: Double?
    var diskAvailable: UInt64?
    var diskTotal: UInt64?
    var temperatures = HomeTemperatures()
    var thermalStatus: HomeThermalStatus = .unknown
    var memoryFraction: Double? {
        guard let memoryUsed, memoryTotal > 0 else { return nil }
        return min(1, Double(memoryUsed) / Double(memoryTotal))
    }

    var diskUsed: UInt64? {
        guard let diskAvailable, let diskTotal, diskTotal > 0 else { return nil }
        return diskTotal - min(diskAvailable, diskTotal)
    }

    var diskFraction: Double? {
        guard let diskUsed, let diskTotal else { return nil }
        return Double(diskUsed) / Double(diskTotal)
    }
}

@Observable @MainActor
final class HomeSystemMonitor {
    // Only a change in the warning row's visibility affects dashboard layout.
    private(set) var showsThermalGuidance = false
    private(set) var snapshot = HomeSystemSnapshot() {
        didSet {
            let showsGuidance = snapshot.thermalStatus.guidance != nil
            if showsThermalGuidance != showsGuidance {
                showsThermalGuidance = showsGuidance
            }
        }
    }

    // Keep missing readings as gaps, never as zero or a carried-over rate.
    static let historyLimit = 30
    private(set) var history: [HomeSystemSnapshot] = []

    let deviceName = Host.current().localizedName ?? "我的 Mac"
    var macInfo = HomeMacSystemInfo.fallback

    func refreshThermalStatus() {
        snapshot.thermalStatus = HomeThermalStatus(ProcessInfo.processInfo.thermalState)
    }

    /// The view owns this task; leaving Home or deactivating the scene cancels it.
    func run() async {
        let info = await HomeMacSystemInfoReader.shared.read()
        guard !Task.isCancelled else { return }
        macInfo = info
        await sampleLoop()
    }

    private func sampleLoop() async {
        let sampler = HomeSystemSampler()
        var isBaseline = true
        while !Task.isCancelled {
            let next = await sampler.sample()
            guard !Task.isCancelled else { return }
            record(next, isBaseline: isBaseline)
            // Rates need two samples. Warm up quickly on entry, then keep the
            // normal low-frequency refresh while Home remains visible.
            let interval: Duration = isBaseline ? .milliseconds(250) : .seconds(2)
            isBaseline = false
            do { try await Task.sleep(for: interval) } catch { return }
        }
    }

    func record(_ next: HomeSystemSnapshot, isBaseline: Bool = false) {
        if isBaseline {
            history.removeAll(keepingCapacity: true)
        }
        history.append(next)
        if history.count > Self.historyLimit {
            history.removeFirst()
        }
        var displayed = next
        if isBaseline {
            // Re-entering Home resets counter baselines to avoid averaging
            // over time spent away. Keep the last rates until the next sample.
            displayed.cpu = next.cpu ?? snapshot.cpu
            displayed.upload = next.upload ?? snapshot.upload
            displayed.download = next.download ?? snapshot.download
        }
        snapshot = displayed
    }
}

actor HomeSystemSampler {
    private lazy var temperatureReader = HomeTemperatureReader()
    private var previousCPU: [UInt32]?
    private var network = NetworkRateSampler()
    private var lastDiskRead = Date.distantPast
    private var disk: (available: UInt64?, total: UInt64?) = (nil, nil)

    func sample() -> HomeSystemSnapshot {
        var result = HomeSystemSnapshot()
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var cpu = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &cpu) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        if status == KERN_SUCCESS {
            let ticks = [cpu.cpu_ticks.0, cpu.cpu_ticks.1, cpu.cpu_ticks.2, cpu.cpu_ticks.3]
            if let previousCPU {
                result.cpu = Self.cpuFraction(previous: previousCPU, current: ticks)
            }
            previousCPU = ticks
        }
        var memory = vm_statistics64()
        var memoryCount = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let memoryStatus = withUnsafeMutablePointer(to: &memory) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(memoryCount)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &memoryCount)
            }
        }
        var pageSize: vm_size_t = 0
        if memoryStatus == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS {
            // Active, wired and compressed pages; inactive pages can be reclaimed.
            let pages = UInt64(memory.active_count) + UInt64(memory.wire_count) + UInt64(memory.compressor_page_count)
            result.memoryUsed = min(result.memoryTotal, pages * UInt64(pageSize))
        }
        let rates = network.sample()
        result.upload = rates?.upload
        result.download = rates?.download
        if Date().timeIntervalSince(lastDiskRead) >= 30 {
            let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(
                forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
            )
            disk = (
                values?.volumeAvailableCapacityForImportantUsage.map { UInt64(max(0, $0)) },
                values?.volumeTotalCapacity.map { UInt64(max(0, $0)) }
            )
            lastDiskRead = Date()
        }
        result.diskAvailable = disk.available
        result.diskTotal = disk.total
        result.gpu = HomeGPUReader().read()
        result.temperatures = temperatureReader.read()
        result.thermalStatus = HomeThermalStatus(ProcessInfo.processInfo.thermalState)
        return result
    }

    nonisolated static func cpuFraction(previous: [UInt32], current: [UInt32]) -> Double? {
        guard previous.count == 4, current.count == 4 else { return nil }
        let delta = zip(previous, current).map { UInt64($1 &- $0) }
        let total = delta.reduce(0, +)
        guard total > 0 else { return nil }
        return min(1, max(0, 1 - Double(delta[Int(CPU_STATE_IDLE)]) / Double(total)))
    }

    nonisolated static func systemString(_ key: String) -> String? {
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &bytes, &size, nil, 0) == 0 else { return nil }
        return String(bytes: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, encoding: .utf8)
    }
}
