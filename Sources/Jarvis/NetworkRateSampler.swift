import Darwin
import Foundation

struct NetworkRates: Equatable, Sendable {
    // Bytes per second. The dashboard and status item use different display units.
    var upload = 0.0
    var download = 0.0
}

struct NetworkRateSampler {
    struct Counters {
        let sent: UInt64
        let received: UInt64
    }

    private var previous: (interfaces: [UInt16: Counters], time: TimeInterval)?

    mutating func sample() -> NetworkRates? {
        sample(interfaces: Self.readInterfaces(), at: ProcessInfo.processInfo.systemUptime)
    }

    mutating func sample(interfaces: [UInt16: Counters], at time: TimeInterval) -> NetworkRates? {
        defer { previous = (interfaces, time) }
        guard let previous, time > previous.time else { return nil }
        let elapsed = time - previous.time
        var rates: NetworkRates?
        for (index, current) in interfaces {
            guard let old = previous.interfaces[index],
                  current.sent >= old.sent, current.received >= old.received else { continue }
            var total = rates ?? NetworkRates()
            total.upload += Double(current.sent - old.sent) / elapsed
            total.download += Double(current.received - old.received) / elapsed
            rates = total
        }
        return rates
    }

    /// NET_RT_IFLIST2 supplies 64-bit byte counters; getifaddrs wraps every 4 GiB.
    private static func readInterfaces() -> [UInt16: Counters] {
        var mib = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        let count = u_int(mib.count)
        var size = 0
        guard sysctl(&mib, count, nil, &size, nil, 0) == 0, size > 0 else { return [:] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, count, &bytes, &size, nil, 0) == 0 else { return [:] }
        return bytes.withUnsafeBytes { buffer in
            var result: [UInt16: Counters] = [:]
            let headerSize = MemoryLayout<if_msghdr2>.size
            var offset = 0
            while offset + headerSize <= size {
                let header = buffer.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                let length = Int(header.ifm_msglen)
                guard length > 0, offset + length <= size else { break }
                defer { offset += length }
                guard header.ifm_type == RTM_IFINFO2,
                      header.ifm_flags & (IFF_UP | IFF_RUNNING) == IFF_UP | IFF_RUNNING,
                      length >= headerSize + MemoryLayout<sockaddr_dl>.size else { continue }
                let address = buffer.loadUnaligned(fromByteOffset: offset + headerSize, as: sockaddr_dl.self)
                // Count Wi-Fi and Ethernet once, excluding loopback and VPN tunnels.
                let physical = withUnsafeBytes(of: address.sdl_data) { $0.prefix(Int(address.sdl_nlen)).starts(with: "en".utf8) }
                guard physical else { continue }
                result[header.ifm_index] = Counters(sent: header.ifm_data.ifi_obytes, received: header.ifm_data.ifi_ibytes)
            }
            return result
        }
    }
}
