import Foundation
import Network
import UniformTypeIdentifiers

final class HTTPServer: @unchecked Sendable {
    let ip: String
    var endpoint = TransferEndpoint()
    var codeStore: TransferCodeStore?
    var attempts: PairingAttempts
    fileprivate let historyScope = UUID().uuidString
    let sharedDirectory: URL
    let receivedDirectory: URL
    let maxBytes: Int64
    var onReady: ((UInt16) -> Void)?
    var onFailure: ((String) -> Void)?
    var onTransfer: ((Transfer) -> Void)?
    var onDevices: (([LANConnectedDevice]) -> Void)?

    fileprivate let queue = DispatchQueue(label: "com.wesley.LANShare.server")
    private var listener: NWListener?
    private var clients: [UUID: HTTPConnection] = [:]
    private struct DeviceSession {
        var ipAddress: String
        var lastSeen: Date
        let connectedAt: Date
        let colorHue: Double
    }

    private var sessions: [String: DeviceSession] = [:]
    private var nextDeviceColorIndex = 0
    private var transferRecords: [UUID: Transfer] = [:]
    private var transferOrder: [UUID] = []
    fileprivate var uploadSessions: [UUID: String] = [:]
    private struct DownloadProgress {
        let name: String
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

    fileprivate func cancelTransfer(_ id: UUID) -> Bool {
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
    fileprivate func canAccess(_ id: UUID, session: String, ip: String) -> Bool {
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
                self.downloads[task.id] = DownloadProgress(name: name, total: Int64(size))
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

    fileprivate func receiveText(_ text: String) -> Transfer? {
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

    fileprivate func offerUpload(name: String, size: Int64, query: [String: String], sessionID: String) -> UploadOfferResult {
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

    fileprivate func acceptedUpload(id: UUID, name: String, size: Int64) -> Transfer? {
        guard let task = transferRecords[id], task.direction == .upload,
              task.status == .accepted, task.name == name, task.total == size else { return nil }
        return task
    }

    fileprivate func failMissingResource(_ id: UUID) {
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

    fileprivate func finished(_ id: UUID) {
        clients.removeValue(forKey: id)
    }

    fileprivate func emit(_ transfer: Transfer) {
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
        var progress = downloads[id] ?? DownloadProgress(name: name, total: total)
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

    fileprivate func failDownload(id: UUID, connectionID: UUID, reason: String) {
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

    fileprivate func ipAddress(for sessionID: String) -> String {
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
        let hue = (Double(nextDeviceColorIndex) * 0.61803398875).truncatingRemainder(dividingBy: 1)
        nextDeviceColorIndex += 1
        sessions[id] = DeviceSession(ipAddress: clientIP, lastSeen: now, connectedAt: now, colorHue: hue)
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
                return LANConnectedDevice(id: ipAddress, ipAddress: ipAddress, connectedAt: firstSession.value.connectedAt, colorHue: firstSession.value.colorHue)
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
}

private enum UploadOfferResult {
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

final class HTTPConnection: @unchecked Sendable {
    let id = UUID()
    private let connection: NWConnection
    private unowned let server: HTTPServer
    private var headerBuffer = Data()
    private var requestHandled = false
    private var file: FileHandle?
    private var temporaryURL: URL?
    private var finalURL: URL?
    private var transfer: Transfer?
    private struct DownloadRequest {
        let id: UUID
        let start: Int64
        let length: Int64
        var sent: Int64 = 0
    }

    private var downloadRequest: DownloadRequest?
    private var received: Int64 = 0
    private var expected: Int64 = 0
    private var lastProgressDate = Date()
    private var lastProgressBytes: Int64 = 0
    private var timeoutGeneration = 0
    private var closed = false
    private var rejectedRemaining: Int64?
    private var rejectionResponseSent = false
    private var pendingTextBody: Data?
    private var pendingTextLength = 0
    private struct RequestHead {
        let method: String
        let components: URLComponents
        let headers: [String: String]
    }

    private var clientIPAddress: String {
        guard case let .hostPort(host, _) = connection.endpoint else { return "未知 IP" }
        let value = host.debugDescription
        return value.isEmpty ? "未知 IP" : value
    }

    fileprivate var transferID: UUID? {
        downloadRequest?.id ?? transfer?.id
    }

    init(connection: NWConnection, server: HTTPServer) {
        self.connection = connection; self.server = server
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            if case .failed = state {
                self.fail("连接中断")
            }
            if case .cancelled = state {
                self.fail("连接已取消")
            }
        }
        connection.start(queue: server.queue)
        armTimeout()
        read()
    }

    func cancel() {
        fail("已取消")
    }

    private func armTimeout() {
        timeoutGeneration += 1
        let generation = timeoutGeneration
        server.queue.asyncAfter(deadline: .now() + 60) { [weak self] in
            guard let self, !self.closed, self.timeoutGeneration == generation else { return }
            self.fail("连接超时")
        }
    }

    private func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, complete, error in
            guard let self, !self.closed else { return }
            if let error {
                self.fail(error.localizedDescription); return
            }
            if let data, !data.isEmpty {
                self.armTimeout()
                if self.requestHandled {
                    if var textBody = self.pendingTextBody {
                        textBody.append(data)
                        if textBody.count > self.pendingTextLength {
                            self.pendingTextBody = nil
                            self.respond(400, "请求内容过长")
                        } else if textBody.count == self.pendingTextLength {
                            self.pendingTextBody = nil
                            self.handleTextOffer(textBody)
                        } else {
                            self.pendingTextBody = textBody
                        }
                    } else if let remaining = self.rejectedRemaining {
                        self.rejectedRemaining = max(0, remaining - Int64(data.count))
                        if self.rejectedRemaining == 0, self.rejectionResponseSent {
                            self.close()
                        }
                    } else {
                        self.acceptBody(data)
                    }
                } else {
                    self.headerBuffer.append(data); self.parseHeaderIfReady()
                }
            }
            if complete {
                if self.rejectedRemaining != nil {
                    if self.rejectionResponseSent {
                        self.close()
                    }; return
                }
                if self.transfer?.direction == .upload, self.received != self.expected {
                    self.fail("接收字节数与 Content-Length 不符")
                } else if !self.requestHandled {
                    self.close()
                }
                return
            }
            if !self.closed, self.transfer?.direction == .upload || !self.requestHandled || self.pendingTextBody != nil || (self.rejectedRemaining ?? 0) > 0 {
                self.read()
            }
        }
    }

    private func parseHeaderIfReady() {
        let separator = Data([13, 10, 13, 10])
        guard let range = headerBuffer.range(of: separator) else {
            if headerBuffer.count > 16384 {
                respond(431, "请求头过大")
            }
            return
        }
        let headData = headerBuffer.subdata(in: 0 ..< range.lowerBound)
        let body = headerBuffer.subdata(in: range.upperBound ..< headerBuffer.count)
        headerBuffer.removeAll(keepingCapacity: false)

        guard let request = parseRequestHead(headData) else { return }
        requestHandled = true
        let query = Dictionary(
            (request.components.queryItems ?? []).compactMap { item -> (String, String)? in
                item.value.map { (item.name, $0) }
            },
            uniquingKeysWith: { first, _ in first }
        )
        guard server.endpoint.accepts(request.headers, ip: server.ip) else { respond(403, "地址或来源不匹配"); return }
        guard !serveEntry(request) else { return }
        guard let session = server.session(for: request.headers, clientIP: clientIPAddress) else {
            respond(401, "连接已过期，请重新输入连接码")
            return
        }
        routeRequest(request, query: query, body: body, session: session)
    }

    private func parseRequestHead(_ data: Data) -> RequestHead? {
        guard let head = String(data: data, encoding: .utf8) else {
            respond(400, "无效请求")
            return nil
        }
        let lines = head.components(separatedBy: "\r\n")
        guard let firstLine = lines.first else {
            respond(400, "无效请求")
            return nil
        }
        let first = firstLine.split(separator: " ")
        guard first.count == 3, first[2].hasPrefix("HTTP/1."),
              let components = URLComponents(string: "http://localhost" + first[1])
        else {
            respond(400, "无效请求")
            return nil
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else {
                respond(400, "无效请求头")
                return nil
            }
            let name = line[..<colon].lowercased()
            if headers[name] != nil {
                respond(400, "重复请求头")
                return nil
            }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return RequestHead(method: String(first[0]), components: components, headers: headers)
    }

    /// A bookmark or installed app opens the same root before and after pairing.
    private func serveEntry(_ request: RequestHead) -> Bool {
        let path = request.components.path
        if request.method == "POST", path == "/api/pair" {
            let result = server.pair(headers: request.headers, client: clientIPAddress)
            sendHeaders(result.status, extra: result.headers, length: 0) { [weak self] in self?.finishOutput() }
            return true
        }
        guard request.method == "GET" || request.method == "HEAD" else { return false }
        let resource = TransferWebApp.resource(path: path, ip: clientIPAddress, scope: server.historyScope, canRemember: server.codeStore != nil) {
            server.session(for: request.headers, clientIP: clientIPAddress) != nil
        }
        guard let resource else { return false }
        let head = request.method == "HEAD"
        sendHeaders(200, extra: resource.headers, length: Int64(resource.data.count)) { [weak self] in
            head ? self?.finishOutput() : self?.send(resource.data)
        }
        return true
    }

    private func routeRequest(
        _ request: RequestHead,
        query: [String: String],
        body: Data,
        session: String
    ) {
        let method = request.method
        let headers = request.headers
        if let id = query["id"].flatMap(UUID.init(uuidString:)), !server.canAccess(id, session: session, ip: clientIPAddress) {
            respond(404, "任务不存在")
            return
        }
        switch (method, request.components.path) {
        case ("GET", "/api/offer"):
            downloadOffer(for: session)
        case ("POST", "/api/offer-text"):
            guard headers["transfer-encoding"] == nil, let length = headers["content-length"].flatMap(Int.init),
                  length > 0, length <= 200_000, body.count <= length else { respond(400, "文本请求无效"); return }
            if body.count == length {
                handleTextOffer(body)
            } else {
                pendingTextBody = body
                pendingTextLength = length
            }
        case ("POST", "/api/accept-text"):
            guard let value = query["id"], let id = UUID(uuidString: value),
                  var task = server.transferRecord(id), task.isText, task.direction == .download, task.isInProgress else { respond(404, "文本任务不存在"); return }
            task.done = task.total
            task.status = .completed
            task.detail = "已接收"
            server.emit(task)
            respond(200, "已接收")
        case ("POST", "/api/offer-upload"):
            respondToUploadOffer(query: query, session: session)
        case ("GET", "/api/transfer"):
            guard let value = query["id"], let id = UUID(uuidString: value) else { respond(400, "无效任务"); return }
            transferStatus(id)
        case ("POST", "/api/cancel"):
            guard let value = query["id"], let id = UUID(uuidString: value) else { respond(400, "无效任务"); return }
            guard server.cancelTransfer(id) else { respond(404, "任务不存在"); return }
            respond(200, "已取消")
        case ("GET", "/api/thumbnail"):
            thumbnail(query["id"], session: session)
        case ("GET", "/api/file"), ("HEAD", "/api/file"):
            serveFile(query, range: headers["range"], headOnly: method == "HEAD")
        case ("PUT", "/api/upload"):
            guard let name = query["name"], let value = query["id"], let taskID = UUID(uuidString: value)
            else { respond(400, "无效任务"); return }
            guard headers["transfer-encoding"] == nil, let lengthString = headers["content-length"],
                  let length = Int64(lengthString), length >= 0 else { respond(411, "需要 Content-Length"); return }
            beginUpload(taskID: taskID, name: name, length: length, initial: body)
        default: respond(404, "找不到请求的内容")
        }
    }

    private func validName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && name == (name as NSString).lastPathComponent && !name.contains("\\") && !name.hasPrefix(".") && name.unicodeScalars.allSatisfy { $0.value >= 32 && $0.value != 127 }
    }

    private func respondToUploadOffer(query: [String: String], session: String) {
        guard let name = query["name"], validName(name), let size = query["size"].flatMap(Int64.init),
              size >= 0, size <= server.maxBytes else { respond(400, "无效文件"); return }
        switch server.offerUpload(name: name, size: size, query: query, sessionID: session) {
        case let .ready(task):
            let data = (try? JSONSerialization.data(withJSONObject: ["id": task.id.uuidString])) ?? Data("{}".utf8)
            sendHeaders(201, extra: ["Content-Type: application/json; charset=utf-8"], length: Int64(data.count)) { [weak self] in self?.send(data) }
        case let .rejected(code, message):
            respond(code, message)
        }
    }

    private func handleTextOffer(_ body: Data) {
        guard let payload = try? JSONSerialization.jsonObject(with: body) as? [String: String],
              let text = payload["text"], !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let task = server.receiveText(text) else { respond(400, "文本无效或当前有传输任务"); return }
        let data = (try? JSONSerialization.data(withJSONObject: ["id": task.id.uuidString])) ?? Data("{}".utf8)
        sendHeaders(201, extra: ["Content-Type: application/json; charset=utf-8"], length: Int64(data.count)) { [weak self] in self?.send(data) }
    }

    private func downloadOffer(for sessionID: String) {
        guard let task = server.currentDownloadOffer(for: server.ipAddress(for: sessionID)) else {
            sendHeaders(204, extra: ["Cache-Control: no-store", "X-Jarvis-Accent: " + TransferAccent.value], length: 0) { [weak self] in self?.finishOutput() }
            return
        }
        var payload: [String: Any] = [
            "id": task.id.uuidString,
            "name": task.name,
            "size": task.total,
            "displaySize": TransferByteCount.string(from: task.total),
            "type": task.isText ? "text" : "file",
            "text": task.textContent ?? ""
        ]
        if let batchID = task.batchID, let batchIndex = task.batchIndex, let batchCount = task.batchCount, batchCount > 1 {
            payload["batchID"] = batchID.uuidString
            payload["batchIndex"] = batchIndex
            payload["batchCount"] = batchCount
            if let names = task.batchFileNames, names.count > 1 {
                payload["names"] = names
            }
        }
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        sendHeaders(200, extra: ["Content-Type: application/json; charset=utf-8", "Cache-Control: no-store", "X-Jarvis-Accent: " + TransferAccent.value], length: Int64(data.count)) { [weak self] in self?.send(data) }
    }
}

extension HTTPConnection {
    private func serveFile(_ query: [String: String], range: String?, headOnly: Bool) {
        guard let id = query["id"].flatMap(UUID.init(uuidString:)) else { respond(400, "无效任务"); return }
        download(taskID: id, range: range, headOnly: headOnly, inline: query["inline"] == "1")
    }

    private func thumbnail(_ value: String?, session: String) {
        guard let id = value.flatMap(UUID.init(uuidString:)), let task = server.transferRecord(id),
              task.direction == .download || server.uploadSessions[id] == session
        else { respond(404, "任务不存在"); return }
        TransferPreview.render(task, on: server.queue) { [weak self] data in
            guard let self, !self.closed else { return }
            guard let data else { self.respond(410, "预览不可用"); return }
            self.sendHeaders(200, extra: ["Content-Type: image/png", "Cache-Control: no-store"], length: Int64(data.count)) { [weak self] in self?.send(data) }
        }
    }

    private func transferStatus(_ id: UUID) {
        guard let task = server.transferRecord(id) else { respond(404, "任务不存在"); return }
        let data = (try? JSONSerialization.data(withJSONObject: [
            "status": task.status.rawValue,
            "done": task.done,
            "total": task.total,
            "detail": task.detail
        ])) ?? Data("{}".utf8)
        sendHeaders(200, extra: ["Content-Type: application/json; charset=utf-8", "Cache-Control: no-store"], length: Int64(data.count)) { [weak self] in self?.send(data) }
    }

    private func beginUpload(taskID: UUID, name: String, length: Int64, initial: Data) {
        guard validName(name) else { rejectUpload(400, "无效文件名", length: length, initial: initial.count); return }
        guard length <= server.maxBytes else { rejectUpload(413, "文件超过单文件上限", length: length, initial: initial.count); return }
        guard let offered = server.acceptedUpload(id: taskID, name: name, size: length) else {
            rejectUpload(409, "任务尚未被接收", length: length, initial: initial.count); return
        }
        let free = ((try? FileManager.default.attributesOfFileSystem(forPath: server.receivedDirectory.path))?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        guard free > length + 16_777_216 else { rejectUpload(507, "接收目录磁盘空间不足", length: length, initial: initial.count); return }
        let temp = server.receivedDirectory.appendingPathComponent(".lanshare-\(id.uuidString).part")
        guard FileManager.default.createFile(atPath: temp.path, contents: nil), let handle = try? FileHandle(forWritingTo: temp) else { rejectUpload(500, "无法创建接收文件", length: length, initial: initial.count); return }
        file = handle; temporaryURL = temp; finalURL = server.receivedDirectory.appendingPathComponent(name)
        expected = length
        transfer = offered
        transfer?.status = .active
        transfer?.detail = ""
        server.emit(transfer!)
        if !initial.isEmpty {
            acceptBody(initial)
        } else if length == 0 {
            finishUpload()
        }
    }

    private func uniqueDestination(for name: String) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = server.receivedDirectory.appendingPathComponent(name)
        var index = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let suffix = "\(base)(\(index))" + (ext.isEmpty ? "" : ".\(ext)")
            candidate = server.receivedDirectory.appendingPathComponent(suffix)
            index += 1
        }
        return candidate
    }

    private func acceptBody(_ data: Data) {
        guard transfer?.direction == .upload, !closed else { return }
        guard received + Int64(data.count) <= expected else { fail("接收数据超过 Content-Length"); return }
        do { try file?.write(contentsOf: data) }
        catch { fail("写入失败：\(error.localizedDescription)"); return }
        received += Int64(data.count)
        updateProgress(received)
        if received == expected {
            finishUpload()
        }
    }

    private func finishUpload() {
        guard let temp = temporaryURL, let final = finalURL else { fail("接收文件不可用"); return }
        do {
            try file?.close(); file = nil
            let destination = uniqueDestination(for: final.lastPathComponent)
            try FileManager.default.moveItem(at: temp, to: destination)
            temporaryURL = nil
            var completed = transfer!; completed.done = expected; completed.status = .completed
            completed.detail = ""; completed.resourceURL = destination
            transfer = completed
            server.emit(completed)
            let json = try JSONSerialization.data(withJSONObject: ["name": destination.lastPathComponent])
            sendHeaders(201, extra: ["Content-Type: application/json; charset=utf-8"], length: Int64(json.count)) { [weak self] in self?.send(json) }
        } catch { fail("保存失败：\(error.localizedDescription)") }
    }

    private func download(taskID: UUID, range: String?, headOnly: Bool, inline: Bool = false) {
        guard let task = server.transferRecord(taskID), task.direction == .download,
              task.status != .cancelled, task.status != .failed,
              let url = task.resourceURL else { respond(404, "任务不存在"); return }
        let name = task.name
        guard task.availableFile != nil,
              let handle = try? FileHandle(forReadingFrom: url)
        else {
            server.failMissingResource(taskID)
            respond(410, "发送文件已不存在")
            return
        }
        guard let size = try? handle.seekToEnd(), size == task.total else { try? handle.close(); server.failMissingResource(taskID); respond(410, "发送文件已改变"); return }
        let total = task.total
        var start: Int64 = 0, end: Int64 = max(0, total - 1), status = 200
        if let range {
            guard range.hasPrefix("bytes="), !range.contains(",") else { try? handle.close(); respond(416, "无效 Range"); return }
            let parts = range.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 2 else { try? handle.close(); respond(416, "无效 Range"); return }
            if parts[0].isEmpty, let suffix = Int64(parts[1]), suffix > 0 {
                start = max(0, total - suffix)
            } else if let value = Int64(parts[0]), value >= 0 {
                start = value
            } else {
                try? handle.close(); respond(416, "无效 Range"); return
            }
            if !parts[1].isEmpty, !parts[0].isEmpty {
                guard let value = Int64(parts[1]), value >= start else { try? handle.close(); respond(416, "无效 Range"); return }
                end = min(value, total - 1)
            }
            guard start < total else { try? handle.close(); sendHeaders(416, extra: ["Content-Range: bytes */\(total)"], length: 0) { [weak self] in self?.close() }; return }
            status = 206
        }
        let length = total == 0 ? 0 : end - start + 1
        let mime = inline
            ? (UTType(filenameExtension: (name as NSString).pathExtension)?.preferredMIMEType ?? "application/octet-stream")
            : "application/octet-stream"
        let disposition = transferContentDisposition(name: name, inline: inline)
        var extra = [
            "Content-Type: \(mime)",
            "Content-Disposition: \(disposition)",
            "Accept-Ranges: bytes",
            "Content-Security-Policy: sandbox",
            "Cache-Control: no-store"
        ]
        if status == 206 {
            extra.append("Content-Range: bytes \(start)-\(end)/\(total)")
        }
        if headOnly {
            try? handle.close(); sendHeaders(status, extra: extra, length: length) { [weak self] in self?.finishOutput() }; return
        }
        let downloadID = taskID
        guard server.beginDownload(id: downloadID, connectionID: id, name: name, total: total, start: start) else {
            try? handle.close()
            respond(409, "下载任务已结束")
            return
        }
        file = handle
        downloadRequest = DownloadRequest(id: downloadID, start: start, length: length)
        do { try handle.seek(toOffset: UInt64(start)) }
        catch { fail("读取失败"); return }
        sendHeaders(status, extra: extra, length: length) { [weak self] in self?.sendFile(remaining: length) }
    }

    private func sendFile(remaining: Int64) {
        guard !closed else { return }
        if remaining == 0 {
            if let request = downloadRequest {
                server.finishDownload(id: request.id, connectionID: id, start: request.start, length: request.length)
                downloadRequest = nil
            }
            finishOutput()
            return
        }
        do {
            let data = try file!.read(upToCount: Int(min(262_144, remaining))) ?? Data()
            guard !data.isEmpty else { fail("源文件读取提前结束"); return }
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                if let error {
                    self.fail(error.localizedDescription); return
                }
                if var request = self.downloadRequest {
                    request.sent += Int64(data.count)
                    self.downloadRequest = request
                    let elapsed = Date().timeIntervalSince(self.lastProgressDate)
                    if request.sent == Int64(data.count) || elapsed >= 0.25 || request.sent == request.length {
                        let speed = Double(request.sent - self.lastProgressBytes) / max(0.001, elapsed)
                        self.lastProgressDate = Date()
                        self.lastProgressBytes = request.sent
                        self.server.updateDownload(id: request.id, connectionID: self.id, start: request.start, sent: request.sent, bytesPerSecond: speed)
                    }
                }
                self.armTimeout()
                self.sendFile(remaining: remaining - Int64(data.count))
            })
        } catch { fail("读取失败：\(error.localizedDescription)") }
    }

    private func updateProgress(_ count: Int64) {
        guard var task = transfer else { return }
        task.done = count
        let elapsed = Date().timeIntervalSince(lastProgressDate)
        if elapsed >= 0.25 || count == task.total {
            task.bytesPerSecond = Double(count - lastProgressBytes) / max(0.001, elapsed)
            lastProgressDate = Date(); lastProgressBytes = count
            transfer = task; server.emit(task)
        }
    }

    private func rejectUpload(_ status: Int, _ message: String, length: Int64, initial: Int) {
        rejectedRemaining = max(0, length - Int64(initial))
        let data = Data(message.utf8)
        sendHeaders(status, extra: ["Content-Type: text/plain; charset=utf-8"], length: Int64(data.count)) { [weak self] in
            guard let self else { return }
            self.connection.send(content: data, completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                if let error {
                    self.fail(error.localizedDescription); return
                }
                self.rejectionResponseSent = true
                if self.rejectedRemaining == 0 {
                    self.close()
                }
            })
        }
    }

    private func respond(_ status: Int, _ message: String) {
        let data = Data(message.utf8)
        sendHeaders(status, extra: ["Content-Type: text/plain; charset=utf-8"], length: Int64(data.count)) { [weak self] in self?.send(data) }
    }

    private func sendHeaders(_ status: Int, extra: [String], length: Int64, then action: @escaping @Sendable () -> Void) {
        let reason: [Int: String] = [200: "OK", 201: "Created", 204: "No Content", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 409: "Conflict", 410: "Gone", 411: "Length Required", 413: "Payload Too Large", 416: "Range Not Satisfiable", 429: "Too Many Requests", 431: "Request Header Fields Too Large", 500: "Internal Server Error", 507: "Insufficient Storage"]
        let lines = ["HTTP/1.1 \(status) \(reason[status] ?? "Error")", "Content-Length: \(length)", "Connection: close", "X-Content-Type-Options: nosniff"] + extra
        connection.send(content: Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8), completion: .contentProcessed { [weak self] error in
            if let error {
                self?.fail(error.localizedDescription)
            } else {
                action()
            }
        })
    }

    private func send(_ data: Data) {
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if let error {
                self?.fail(error.localizedDescription)
            } else {
                self?.finishOutput()
            }
        })
    }

    private func finishOutput() {
        connection.send(
            content: nil,
            contentContext: .finalMessage,
            isComplete: true,
            completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                if let error {
                    self.fail(error.localizedDescription)
                    return
                }
                self.server.queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.close() }
            }
        )
    }

    private func fail(_ reason: String) {
        guard !closed else { return }
        if let request = downloadRequest {
            if reason == "源文件读取提前结束" || reason.hasPrefix("读取失败") {
                server.failDownload(id: request.id, connectionID: id, reason: reason)
            } else {
                server.abandonDownload(id: request.id, connectionID: id, start: request.start, sent: request.sent)
            }
            downloadRequest = nil
            close()
            return
        }
        if var task = transfer, task.status == .active {
            task.status = reason == "已取消" || reason == "连接已取消" ? .cancelled : .failed
            task.detail = reason; server.emit(task)
        }
        close()
    }

    private func close() {
        guard !closed else { return }
        closed = true; timeoutGeneration += 1
        try? file?.close(); file = nil
        if let temporaryURL {
            try? FileManager.default.removeItem(at: temporaryURL)
        }
        connection.cancel(); server.finished(id)
    }
}
