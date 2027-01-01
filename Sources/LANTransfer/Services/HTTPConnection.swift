import Foundation
import Network
import UniformTypeIdentifiers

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

    private var clientIPAddress: String {
        guard case let .hostPort(host, _) = connection.endpoint else { return "未知 IP" }
        let value = host.debugDescription
        return value.isEmpty ? "未知 IP" : value
    }

    var transferID: UUID? {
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
                self.receiveChunk(data)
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

    private func receiveChunk(_ data: Data) {
        armTimeout()
        guard requestHandled else {
            headerBuffer.append(data)
            parseHeaderIfReady()
            return
        }
        if var textBody = pendingTextBody {
            textBody.append(data)
            if textBody.count > pendingTextLength {
                pendingTextBody = nil
                respond(400, "请求内容过长")
            } else if textBody.count == pendingTextLength {
                pendingTextBody = nil
                handleTextOffer(textBody)
            } else {
                pendingTextBody = textBody
            }
        } else if let remaining = rejectedRemaining {
            rejectedRemaining = max(0, remaining - Int64(data.count))
            if rejectedRemaining == 0, rejectionResponseSent {
                close()
            }
        } else {
            acceptBody(data)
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

        let request: HTTPRequestHead
        do {
            request = try HTTPRequestHead.parse(headData)
        } catch {
            respond(400, error.message)
            return
        }
        requestHandled = true
        guard server.endpoint.accepts(request.headers, ip: server.ip) else { respond(403, "地址或来源不匹配"); return }
        guard !serveEntry(request) else { return }
        guard let session = server.session(for: request.headers, clientIP: clientIPAddress) else {
            respond(401, "连接已过期，请重新输入连接码")
            return
        }
        routeRequest(request, body: body, session: session)
    }

    /// A bookmark or installed app opens the same root before and after pairing.
    private func serveEntry(_ request: HTTPRequestHead) -> Bool {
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

    private func routeRequest(_ request: HTTPRequestHead, body: Data, session: String) {
        let query = request.query
        let method = request.method
        let headers = request.headers
        if let id = query["id"].flatMap(UUID.init(uuidString:)), !server.canAccess(id, session: session, ip: clientIPAddress) {
            respond(404, "任务不存在")
            return
        }
        switch (method, request.components.path) {
        case ("GET", "/api/offer"):
            downloadOffer(for: session)
        case ("POST", _):
            routePost(request, query: query, body: body, session: session)
        case ("GET", "/api/transfer"):
            guard let value = query["id"], let id = UUID(uuidString: value) else { respond(400, "无效任务"); return }
            transferStatus(id)
        case ("GET", "/api/thumbnail"):
            thumbnail(query["id"], session: session)
        case ("GET", "/api/file"), ("HEAD", "/api/file"):
            serveFile(query, range: headers["range"], headOnly: method == "HEAD")
        case ("PUT", "/api/upload"):
            receiveUpload(query: query, headers: headers, body: body)
        default: respond(404, "找不到请求的内容")
        }
    }

    private func routePost(_ request: HTTPRequestHead, query: [String: String], body: Data, session: String) {
        switch request.components.path {
        case "/api/offer-text":
            receiveTextOffer(headers: request.headers, body: body)
        case "/api/accept-text":
            guard let value = query["id"], let id = UUID(uuidString: value),
                  var task = server.transferRecord(id), task.isText, task.direction == .download, task.isInProgress else { respond(404, "文本任务不存在"); return }
            task.done = task.total
            task.status = .completed
            task.detail = "已接收"
            server.emit(task)
            respond(200, "已接收")
        case "/api/offer-upload":
            respondToUploadOffer(query: query, session: session)
        case "/api/cancel":
            guard let value = query["id"], let id = UUID(uuidString: value) else { respond(400, "无效任务"); return }
            guard server.cancelTransfer(id) else { respond(404, "任务不存在"); return }
            respond(200, "已取消")
        default: respond(404, "找不到请求的内容")
        }
    }

    private func receiveUpload(query: [String: String], headers: [String: String], body: Data) {
        guard let name = query["name"], let value = query["id"], let taskID = UUID(uuidString: value)
        else { respond(400, "无效任务"); return }
        guard headers["transfer-encoding"] == nil, let lengthString = headers["content-length"],
              let length = Int64(lengthString), length >= 0 else { respond(411, "需要 Content-Length"); return }
        beginUpload(taskID: taskID, name: name, length: length, initial: body)
    }

    private func receiveTextOffer(headers: [String: String], body: Data) {
        guard headers["transfer-encoding"] == nil, let length = headers["content-length"].flatMap(Int.init),
              length > 0, length <= 200_000, body.count <= length else { respond(400, "文本请求无效"); return }
        if body.count == length {
            handleTextOffer(body)
        } else {
            pendingTextBody = body
            pendingTextLength = length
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
        guard var offered = server.acceptedUpload(id: taskID, name: name, size: length) else {
            rejectUpload(409, "任务尚未被接收", length: length, initial: initial.count); return
        }
        let free = ((try? FileManager.default.attributesOfFileSystem(forPath: server.receivedDirectory.path))?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        guard free > length + 16_777_216 else { rejectUpload(507, "接收目录磁盘空间不足", length: length, initial: initial.count); return }
        let temp = server.receivedDirectory.appendingPathComponent(".lanshare-\(id.uuidString).part")
        guard FileManager.default.createFile(atPath: temp.path, contents: nil), let handle = try? FileHandle(forWritingTo: temp) else { rejectUpload(500, "无法创建接收文件", length: length, initial: initial.count); return }
        file = handle; temporaryURL = temp; finalURL = server.receivedDirectory.appendingPathComponent(name)
        expected = length
        offered.status = .active
        offered.detail = ""
        transfer = offered
        server.emit(offered)
        if !initial.isEmpty {
            acceptBody(initial)
        } else if length == 0 {
            finishUpload()
        }
    }

    private func acceptBody(_ data: Data) {
        guard transfer?.direction == .upload, !closed else { return }
        guard received + Int64(data.count) <= expected else { fail("接收数据超过 Content-Length"); return }
        guard let file else { fail("接收文件不可用"); return }
        do {
            try file.write(contentsOf: data)
        } catch {
            fail("写入失败：\(error.localizedDescription)")
            return
        }
        received += Int64(data.count)
        updateProgress(received)
        if received == expected {
            finishUpload()
        }
    }

    private func finishUpload() {
        guard var completed = transfer, let temp = temporaryURL, let final = finalURL else { fail("接收文件不可用"); return }
        do {
            try file?.close(); file = nil
            let destination = server.uniqueDestination(for: final.lastPathComponent)
            try FileManager.default.moveItem(at: temp, to: destination)
            temporaryURL = nil
            completed.done = expected
            completed.status = .completed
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
        let start: Int64, end: Int64, status: Int
        if let range {
            guard let selection = HTTPDownloadRange.parse(range, total: total) else { try? handle.close(); respond(416, "无效 Range"); return }
            start = selection.start
            end = selection.end
            guard start < total else { try? handle.close(); sendHeaders(416, extra: ["Content-Range: bytes */\(total)"], length: 0) { [weak self] in self?.close() }; return }
            status = 206
        } else {
            start = 0
            end = total - 1
            status = 200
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
        do {
            try handle.seek(toOffset: UInt64(start))
        } catch {
            fail("读取失败")
            return
        }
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
            guard let file else { fail("发送文件不可用"); return }
            let data = try file.read(upToCount: Int(min(262_144, remaining))) ?? Data()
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
