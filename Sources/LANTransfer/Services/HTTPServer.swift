import Foundation
import Network

final class HTTPServer: @unchecked Sendable {
    let ip: String
    var endpoint = TransferEndpoint()
    var codeStore: TransferCodeStore?
    var attempts: PairingAttempts
    let historyScope = UUID().uuidString
    let sharedDirectory: URL
    let receivedDirectory: URL
    let maxBytes: Int64
    var onReady: ((UInt16) -> Void)?
    var onFailure: ((String) -> Void)?
    var onTransfer: ((Transfer) -> Void)?
    var onDevices: (([LANConnectedDevice]) -> Void)?

    let queue = DispatchQueue(label: "com.wesley.LANShare.server")
    private var listener: NWListener?
    private var clients: [UUID: HTTPConnection] = [:]
    private struct DeviceSession {
        var ipAddress: String
        var lastSeen: Date
        let connectedAt: Date
    }

    private var sessions: [String: DeviceSession] = [:]
    private var transferRecords: [UUID: Transfer] = [:]
    private var transferOrder: [UUID] = []
    private(set) var uploadSessions: [UUID: String] = [:]
    private struct DownloadProgress {
        let total: Int64
        var completed: [Range<Int64>] = []
        // Android may keep bytes from a connection it closes and resume at the next offset.
        var interrupted: [Range<Int64>] = []
        var inFlight: [UUID: Range<Int64>] = [:]
        var idleGeneration = 0
    }

    private var downloads: [UUID: DownloadProgress] = [:]
    private var uploadBatches: [UUID: OpenUploadBatch] = [:]
    private var stopped = false

    init(ip: String, token: String, sharedDirectory: URL, receivedDirectory: URL, maxBytes: Int64) {
        self.ip = ip; attempts = PairingAttempts(code: token); self.sharedDirectory = sharedDirectory
        self.receivedDirectory = receivedDirectory; self.maxBytes = maxBytes
    }

    func start(fixedPort: UInt16? = nil) {
        queue.async {
            if let fixedPort, TransferEndpoint.ports.contains(fixedPort) {
                self.listen(ports: [fixedPort], retries: 10)
            } else {
                self.listen(ports: self.endpoint.candidates[...])
            }
        }
    }

    func stop() {
        queue.async {
            self.stopped = true
            self.listener?.cancel(); self.listener = nil
            for var task in Array(self.transferRecords.values) where task.isInProgress {
                task.status = .cancelled
                task.bytesPerSecond = 0
                task.detail = "共享已停止"
                self.emit(task)
            }
            for client in Array(self.clients.values) {
                client.cancel()
            }
            self.clients.removeAll(); self.sessions.removeAll(); self.uploadBatches.removeAll()
            self.publishDevices()
        }
    }

    func cancel(_ id: UUID) {
        queue.async { _ = self.cancelTransfer(id) }
    }

    func cancelTransfer(_ id: UUID) -> Bool {
        guard var task = transferRecords[id], task.isInProgress else { return false }
        task.status = .cancelled
        task.bytesPerSecond = 0
        task.detail = "已取消"
        if let batchID = task.batchID {
            uploadBatches.removeValue(forKey: batchID)
        }
        emit(task)
        for client in Array(clients.values) where client.transferID == id {
            client.cancel()
        }
        return true
    }

    func transferRecord(_ id: UUID) -> Transfer? {
        transferRecords[id]
    }

    /// Uploads belong to one browser session. Mac sends target the selected device IP.
    func canAccess(_ id: UUID, session: String, ip: String) -> Bool {
        if let owner = uploadSessions[id] {
            return owner == session
        }
        guard let target = transferRecords[id]?.targetDeviceIP else { return true }
        return target == ip
    }

    private var hasCurrentTask: Bool {
        transferRecords.values.contains(where: \.isInProgress)
    }

    func offerDownload(name: String, to targetDeviceIP: String) async -> Bool {
        if case .started = await prepareDownloadOffer(name: name, to: targetDeviceIP, batch: nil) {
            return true
        }
        return false
    }

    func offerDownload(name: String, to targetDeviceIP: String, batch: DownloadBatch?) async -> UUID? {
        if case let .started(id) = await prepareDownloadOffer(name: name, to: targetDeviceIP, batch: batch) {
            return id
        }
        return nil
    }

    func prepareDownloadOffer(
        name: String,
        to targetDeviceIP: String,
        batch: DownloadBatch?,
        names: [String]? = nil
    ) async -> DownloadOfferResult {
        await withCheckedContinuation { (continuation: CheckedContinuation<DownloadOfferResult, Never>) in
            queue.async {
                let batchCount = batch?.count ?? 1
                let batchIndex = batch?.index ?? 1
                let nameReady = !name.isEmpty && !name.hasPrefix(".") && name == (name as NSString).lastPathComponent
                let batchReady = (1 ... TransferBatchLimit.maximumCount).contains(batchCount)
                    && (1 ... batchCount).contains(batchIndex)
                guard !self.stopped, nameReady, batchReady,
                      self.sessions.values.contains(where: { $0.ipAddress == targetDeviceIP })
                else { continuation.resume(returning: .unavailable); return }
                guard !self.hasCurrentTask else { continuation.resume(returning: .busy); return }
                let url = self.sharedDirectory.appendingPathComponent(name)
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                      values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize
                else { continuation.resume(returning: .unavailable); return }
                var task = Transfer(id: UUID(), name: name, direction: .download, total: Int64(size))
                task.status = .pending
                task.detail = "等待设备接收"
                task.resourceURL = url
                task.targetDeviceIP = targetDeviceIP
                if let batch, batch.count > 1 {
                    task.batchID = batch.id
                    task.batchIndex = batch.index
                    task.batchCount = batch.count
                    if let names, names.count == batch.count {
                        task.batchFileNames = names
                    }
                }
                self.emit(task)
                self.downloads[task.id] = DownloadProgress(total: Int64(size))
                self.armDownloadIdleTimeout(task.id)
                continuation.resume(returning: .started(task.id))
            }
        }
    }

    func offerDownloadText(_ text: String, to targetDeviceIP: String) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            queue.async { [self] in
                let size = Int64(text.utf8.count)
                guard !self.stopped, !self.hasCurrentTask, self.sessions.values.contains(where: { $0.ipAddress == targetDeviceIP }), size > 0, size <= 200_000 else {
                    continuation.resume(returning: false); return
                }
                var task = Transfer(id: UUID(), name: "文本消息", direction: .download, total: size)
                task.status = .pending
                task.detail = "等待设备接收"
                task.textContent = text
                task.targetDeviceIP = targetDeviceIP
                self.emit(task)
                let taskID = task.id
                self.queue.asyncAfter(deadline: .now() + 300) { [weak self] in
                    guard let self, var current = self.transferRecords[taskID], current.status == .pending else { return }
                    current.status = .failed
                    current.detail = "接收等待超时"
                    self.emit(current)
                }
                continuation.resume(returning: true)
            }
        }
    }

    func receiveText(_ text: String) -> Transfer? {
        let size = Int64(text.utf8.count)
        guard !hasCurrentTask, size > 0, size <= 200_000 else { return nil }
        var task = Transfer(id: UUID(), name: "文本消息", direction: .upload, total: size)
        task.textContent = text
        task.done = size
        task.status = .completed
        task.detail = "已接收"
        emit(task)
        return task
    }

    func currentDownloadOffer(for deviceIP: String) -> Transfer? {
        guard let task = transferOrder.compactMap({ transferRecords[$0] }).first(where: {
            $0.direction == .download && $0.status == .pending && ($0.targetDeviceIP == nil || $0.targetDeviceIP == deviceIP)
        }) else { return nil }
        // Text offers are carried in the task record and do not have a file URL.
        if task.isText {
            return task
        }
        guard let url = task.resourceURL,
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              values.fileSize.map(Int64.init) == task.total
        else {
            failMissingResource(task.id)
            return nil
        }
        return task
    }

    func offerUpload(name: String, size: Int64, query: [String: String], sessionID: String) -> UploadOfferResult {
        guard size >= 0, size <= maxBytes else { return .rejected(400, "无效文件") }
        let queued = queuedUpload(from: query, sessionID: sessionID)
        if case let .rejected(code, message) = queued {
            return .rejected(code, message)
        }
        var task = Transfer(id: UUID(), name: name, direction: .upload, total: size)
        uploadSessions[task.id] = sessionID
        task.status = .accepted
        task.detail = "等待设备发送"
        if case let .batch(request) = queued {
            task.batchID = request.id
            task.batchIndex = request.index
            task.batchCount = request.count
            task.batchFileNames = request.names
        }
        emit(task)
        armUploadTimeout(id: task.id)
        return .ready(task)
    }

    func acceptedUpload(id: UUID, name: String, size: Int64) -> Transfer? {
        guard let task = transferRecords[id], task.direction == .upload,
              task.status == .accepted, task.name == name, task.total == size else { return nil }
        return task
    }

    func failMissingResource(_ id: UUID) {
        guard var task = transferRecords[id], task.isInProgress else { return }
        task.status = .failed
        task.detail = "发送文件已不存在"
        emit(task)
    }
}

extension HTTPServer {
    private func listen(ports: ArraySlice<UInt16>, retries: Int = 0) {
        guard !stopped else { return }
        guard let port = ports.first, let nwPort = NWEndpoint.Port(rawValue: port) else {
            onFailure?("端口 53317–53327 均不可用。")
            return
        }
        let parameters = endpoint.parameters()
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(ip), port: nwPort)
        parameters.allowLocalEndpointReuse = true
        do {
            let listener = try NWListener(using: parameters)
            self.listener = listener
            listener.service = NWListener.Service(name: "文件传输", type: endpoint.tls == nil ? "_http._tcp" : "_https._tcp")
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self, let listener, self.listener === listener, !self.stopped else { return }
                switch state {
                case .ready:
                    self.endpoint.preferredPort = port
                    self.onReady?(port)
                case let .failed(error):
                    listener.cancel()
                    self.listener = nil
                    self.listenFailed(error, ports: ports, retries: retries)
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] nwConnection in
                guard let self, !self.stopped else { nwConnection.cancel(); return }
                let client = HTTPConnection(connection: nwConnection, server: self)
                self.clients[client.id] = client
                client.start()
            }
            listener.start(queue: queue)
        } catch {
            listenFailed(error, ports: ports, retries: retries)
        }
    }

    private func listenFailed(_ error: Error, ports: ArraySlice<UInt16>, retries: Int) {
        guard let port = ports.first else { return }
        guard let networkError = error as? NWError, networkError == .posix(.EADDRINUSE) else {
            onFailure?("无法启动共享：\(error.localizedDescription)")
            return
        }
        // NWListener.cancel() releases its socket asynchronously. Never migrate an existing bookmark.
        if retries > 0 {
            queue.asyncAfter(deadline: .now() + .milliseconds(150)) { [weak self] in
                self?.listen(ports: ports, retries: retries - 1)
            }
        } else if ports.count > 1 {
            listen(ports: ports.dropFirst())
        } else {
            onFailure?("端口 \(port) 正在使用中，请关闭占用该端口的服务后重新启动共享。")
        }
    }

    func finished(_ id: UUID) {
        clients.removeValue(forKey: id)
    }

    func emit(_ transfer: Transfer) {
        if transferRecords[transfer.id] == nil {
            transferOrder.insert(transfer.id, at: 0)
        }
        transferRecords[transfer.id] = transfer
        if transferOrder.count > 100 {
            for id in transferOrder.dropFirst(100) {
                transferRecords.removeValue(forKey: id)
                uploadSessions.removeValue(forKey: id)
                downloads.removeValue(forKey: id)
            }
            transferOrder = Array(transferOrder.prefix(100))
        }
        onTransfer?(transfer)
    }

    func beginDownload(id: UUID, connectionID: UUID, name: String, total: Int64, start: Int64) -> Bool {
        guard let existing = transferRecords[id], existing.name == name, existing.total == total,
              existing.direction == .download, existing.status != .cancelled, existing.status != .failed
        else { return false }
        if existing.status == .completed {
            return true
        }
        var progress = downloads[id] ?? DownloadProgress(total: total)
        progress.inFlight[connectionID] = start ..< start
        progress.idleGeneration += 1
        downloads[id] = progress
        return true
    }

    func updateDownload(id: UUID, connectionID: UUID, start: Int64, sent: Int64, bytesPerSecond: Double) {
        guard var progress = downloads[id], var task = transferRecords[id],
              task.status == .pending || task.status == .active
        else { return }
        progress.inFlight[connectionID] = start ..< start + sent
        downloads[id] = progress
        task.status = .active
        task.done = coveredBytes(progress.completed + progress.interrupted + Array(progress.inFlight.values))
        task.bytesPerSecond = bytesPerSecond
        task.detail = ""
        emit(task)
    }

    func finishDownload(id: UUID, connectionID: UUID, start: Int64, length: Int64) {
        guard var progress = downloads[id], var task = transferRecords[id] else { return }
        progress.inFlight.removeValue(forKey: connectionID)
        if length > 0 {
            progress.completed.append(start ..< start + length)
        }
        downloads[id] = progress
        guard task.status != .cancelled, task.status != .failed else { return }
        task.done = coveredBytes(progress.completed + progress.interrupted + Array(progress.inFlight.values))
        task.bytesPerSecond = 0
        if task.done >= progress.total {
            task.done = progress.total
            task.status = .completed
            task.detail = ""
        } else if progress.inFlight.isEmpty {
            task.status = .pending
            task.detail = "等待设备接收"
            armDownloadIdleTimeout(id)
        }
        emit(task)
    }

    func abandonDownload(id: UUID, connectionID: UUID, start: Int64, sent: Int64) {
        guard var progress = downloads[id], var task = transferRecords[id] else { return }
        progress.inFlight.removeValue(forKey: connectionID)
        if sent > 0 {
            progress.interrupted.append(start ..< min(progress.total, start + sent))
        }
        downloads[id] = progress
        guard task.status != .cancelled, task.status != .completed else { return }
        task.done = coveredBytes(progress.completed + progress.interrupted + Array(progress.inFlight.values))
        task.bytesPerSecond = 0
        if progress.inFlight.isEmpty {
            task.status = .pending
            task.detail = "等待设备接收"
            armDownloadIdleTimeout(id)
        }
        emit(task)
    }

    func failDownload(id: UUID, connectionID: UUID, reason: String) {
        guard var progress = downloads[id], var task = transferRecords[id] else { return }
        progress.inFlight.removeValue(forKey: connectionID)
        downloads[id] = progress
        guard task.status != .cancelled, task.status != .completed else { return }
        task.status = .failed
        task.bytesPerSecond = 0
        task.detail = reason
        emit(task)
    }

    private func armDownloadIdleTimeout(_ id: UUID) {
        guard var progress = downloads[id] else { return }
        progress.idleGeneration += 1
        let generation = progress.idleGeneration
        downloads[id] = progress
        queue.asyncAfter(deadline: .now() + 300) { [weak self] in
            guard let self, let progress = self.downloads[id], progress.idleGeneration == generation,
                  progress.inFlight.isEmpty, var task = self.transferRecords[id], task.status == .pending
            else { return }
            task.status = .failed
            task.detail = "设备未继续下载"
            self.emit(task)
        }
    }

    private func coveredBytes(_ ranges: [Range<Int64>]) -> Int64 {
        let sorted = ranges.filter { !$0.isEmpty }.sorted { $0.lowerBound < $1.lowerBound }
        var total: Int64 = 0
        var end: Int64 = 0
        for range in sorted {
            let start = max(end, range.lowerBound)
            if range.upperBound > start {
                total += range.upperBound - start
                end = range.upperBound
            }
        }
        return total
    }

    func updateConnectionCode(_ code: String, codeStore: TransferCodeStore? = nil) {
        queue.async {
            self.attempts.code = code
            self.codeStore = codeStore
        }
    }

    func session(for headers: [String: String], clientIP: String) -> String? {
        let now = Date()
        removeExpiredSessions(now: now)
        guard let key = endpoint.sessionID(in: headers) else { return nil }
        guard var session = sessions[key], session.ipAddress == clientIP else { return nil }
        session.lastSeen = now
        sessions[key] = session
        return key
    }

    func ipAddress(for sessionID: String) -> String {
        sessions[sessionID]?.ipAddress ?? "未知 IP"
    }

    func reapSessions() {
        queue.async { self.removeExpiredSessions(now: Date()) }
    }

    private func removeExpiredSessions(now: Date) {
        let oldCount = sessions.count
        sessions = sessions.filter { now.timeIntervalSince($0.value.lastSeen) < 1800 }
        if sessions.count != oldCount {
            publishDevices()
        }
    }

    func endSession(_ id: String) {
        sessions.removeValue(forKey: id)
        publishDevices()
    }

    func newSession(clientIP: String) -> String {
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "") + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let now = Date()
        sessions[id] = DeviceSession(ipAddress: clientIP, lastSeen: now, connectedAt: now)
        publishDevices()
        return id
    }

    private func publishDevices() {
        // A browser opened on this Mac can connect to the server through its
        // own LAN address. Keep that web session usable, but don't list the
        // Mac itself as a connected peer.
        let devices = Dictionary(grouping: sessions.filter { $0.value.ipAddress != ip }, by: { $0.value.ipAddress })
            .compactMap { ipAddress, matchingSessions -> LANConnectedDevice? in
                guard let firstSession = matchingSessions.min(by: { $0.value.connectedAt < $1.value.connectedAt }) else { return nil }
                return LANConnectedDevice(id: ipAddress, ipAddress: ipAddress, connectedAt: firstSession.value.connectedAt)
            }
            .sorted { $0.connectedAt < $1.connectedAt }
        onDevices?(devices)
    }

    private func queuedUpload(from query: [String: String], sessionID: String) -> QueuedUpload {
        guard !hasCurrentTask else { return .rejected(409, "当前有传输任务") }
        guard query["batch"] != nil || query["index"] != nil || query["count"] != nil else { return .single }
        guard let rawID = query["batch"], let id = UUID(uuidString: rawID),
              let index = query["index"].flatMap(Int.init),
              let count = query["count"].flatMap(Int.init),
              (2 ... TransferBatchLimit.maximumCount).contains(count),
              (1 ... count).contains(index)
        else { return .rejected(400, "无效的多文件任务") }
        if var open = uploadBatches[id] {
            guard open.sessionID == sessionID, open.count == count, open.nextIndex == index else {
                return .rejected(409, "多文件任务不连续")
            }
            let names = open.names
            open.nextIndex += 1
            uploadBatches[id] = open.nextIndex > open.count ? nil : open
            return .batch(UploadBatchRequest(id: id, index: index, count: count, names: names))
        }
        guard index == 1 else { return .rejected(409, "多文件任务不连续") }
        let names = batchFileNames(from: query["names"], count: count)
        uploadBatches[id] = OpenUploadBatch(sessionID: sessionID, count: count, nextIndex: 2, names: names)
        return .batch(UploadBatchRequest(id: id, index: index, count: count, names: names))
    }

    private func batchFileNames(from raw: String?, count: Int) -> [String]? {
        guard let raw, let data = raw.data(using: .utf8),
              let names = try? JSONDecoder().decode([String].self, from: data),
              names.count == count, names.allSatisfy(acceptableFileName)
        else { return nil }
        return names
    }

    private func acceptableFileName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && name == (name as NSString).lastPathComponent
            && !name.contains("\\") && !name.hasPrefix(".")
            && name.unicodeScalars.allSatisfy { $0.value >= 32 && $0.value != 127 }
    }

    private func armUploadTimeout(id: UUID) {
        queue.asyncAfter(deadline: .now() + 300) { [weak self] in
            guard let self, var current = self.transferRecords[id], current.status == .accepted else { return }
            current.status = .failed
            current.detail = "设备未发送文件"
            if let batchID = current.batchID {
                self.uploadBatches.removeValue(forKey: batchID)
            }
            self.emit(current)
        }
    }

    func uniqueDestination(for name: String) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = receivedDirectory.appendingPathComponent(name)
        var index = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let suffix = "\(base)(\(index))" + (ext.isEmpty ? "" : ".\(ext)")
            candidate = receivedDirectory.appendingPathComponent(suffix)
            index += 1
        }
        return candidate
    }
}

enum UploadOfferResult {
    case ready(Transfer)
    case rejected(Int, String)
}

private struct UploadBatchRequest {
    var id: UUID
    var index: Int
    var count: Int
    var names: [String]?
}

private struct OpenUploadBatch {
    var sessionID: String
    var count: Int
    var nextIndex: Int
    var names: [String]?
}

private enum QueuedUpload {
    case single
    case batch(UploadBatchRequest)
    case rejected(Int, String)
}
