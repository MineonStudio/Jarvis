import Foundation
import ImageIO
@testable import LANTransfer
import XCTest

final class HTTPServerTests: XCTestCase {
    private struct Harness {
        let server: HTTPServer
        let root: URL
        let shared: URL
        let received: URL
        let base: URL
        let cookie: String
    }

    private func makeHarness(code: String = "012345") throws -> Harness {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let shared = root.appendingPathComponent("shared")
        let received = root.appendingPathComponent("received")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: received, withIntermediateDirectories: true)
        let server = HTTPServer(ip: "127.0.0.1", token: code, sharedDirectory: shared, receivedDirectory: received, maxBytes: 5 * 1024 * 1024)
        let ready = expectation(description: "listener ready")
        var port: UInt16 = 0
        server.onReady = { value in port = value; ready.fulfill() }
        server.onFailure = { message in XCTFail(message); ready.fulfill() }
        server.start()
        wait(for: [ready], timeout: 5)
        let base = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/"))
        let entry = try request("api/pair", base: base, method: "POST", code: code)
        XCTAssertEqual(entry.0.statusCode, 204)
        let cookie = try XCTUnwrap(entry.0.value(forHTTPHeaderField: "Set-Cookie")?.components(separatedBy: ";").first)
        return Harness(server: server, root: root, shared: shared, received: received, base: base, cookie: cookie)
    }

    private func request(
        _ path: String, base: URL, method: String = "GET", body: Data? = nil,
        code: String? = nil, cookie: String? = nil, range: String? = nil
    ) throws -> (HTTPURLResponse, Data) {
        var input = try URLRequest(url: XCTUnwrap(URL(string: path, relativeTo: base)?.absoluteURL))
        input.httpMethod = method
        input.httpBody = body
        if let code {
            input.setValue(code, forHTTPHeaderField: "X-Jarvis-Code")
        }
        if let cookie {
            input.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        if let range {
            input.setValue(range, forHTTPHeaderField: "Range")
        }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config)
        let done = expectation(description: "\(method) \(path)")
        var output: (HTTPURLResponse, Data)?
        var requestError: Error?
        session.dataTask(with: input) { data, response, error in
            requestError = error
            if let response = response as? HTTPURLResponse {
                output = (response, data ?? Data())
            }
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 5)
        session.invalidateAndCancel()
        if let requestError {
            throw requestError
        }
        return try XCTUnwrap(output)
    }

    private func offer(_ server: HTTPServer, name: String) -> Bool {
        let done = expectation(description: "Mac offer")
        var result = false
        Task { result = await server.offerDownload(name: name, to: "127.0.0.1"); done.fulfill() }
        wait(for: [done], timeout: 5)
        return result
    }

    private func status(_ id: UUID, in harness: Harness) throws -> [String: Any] {
        let response = try request("api/transfer?id=\(id.uuidString)", base: harness.base, cookie: harness.cookie)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: response.1) as? [String: Any])
    }

    func testMacOfferRequiresTaskAndCompletesAfterRanges() throws {
        let harness = try makeHarness()
        defer { harness.server.stop(); try? FileManager.default.removeItem(at: harness.root) }
        let data = Data("hello-world".utf8)
        try data.write(to: harness.shared.appendingPathComponent("small.txt"))

        XCTAssertEqual(try request("api/offer", base: harness.base, cookie: harness.cookie).0.statusCode, 204)
        XCTAssertEqual(try request("api/files", base: harness.base, cookie: harness.cookie).0.statusCode, 404)
        XCTAssertEqual(try request("api/file?name=small.txt", base: harness.base, cookie: harness.cookie).0.statusCode, 400)
        XCTAssertTrue(offer(harness.server, name: "small.txt"))
        XCTAssertFalse(offer(harness.server, name: "small.txt"))

        let offered = try request("api/offer", base: harness.base, cookie: harness.cookie)
        let details = try XCTUnwrap(JSONSerialization.jsonObject(with: offered.1) as? [String: Any])
        let id = try XCTUnwrap(UUID(uuidString: XCTUnwrap(details["id"] as? String)))
        XCTAssertEqual(details["name"] as? String, "small.txt")
        XCTAssertEqual(details["size"] as? Int, data.count)
        XCTAssertEqual(details["displaySize"] as? String, ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))
        XCTAssertEqual(try request("api/offer-upload?name=other.txt&size=1", base: harness.base, method: "POST", cookie: harness.cookie).0.statusCode, 409)

        let unauthorized = try request("api/file?id=\(id.uuidString)&t=012345", base: harness.base)
        XCTAssertEqual(unauthorized.0.statusCode, 401)
        let first = try request("api/file?id=\(id.uuidString)", base: harness.base, cookie: harness.cookie, range: "bytes=0-5")
        XCTAssertEqual(first.0.statusCode, 206)
        XCTAssertEqual(first.1, Data("hello-".utf8))
        XCTAssertEqual(try status(id, in: harness)["status"] as? String, TransferStatus.pending.rawValue)
        let second = try request("api/file?id=\(id.uuidString)", base: harness.base, cookie: harness.cookie, range: "bytes=6-10")
        XCTAssertEqual(second.0.statusCode, 206)
        XCTAssertEqual(second.1, Data("world".utf8))
        XCTAssertEqual(try status(id, in: harness)["status"] as? String, TransferStatus.completed.rawValue)
        XCTAssertEqual(try request("api/offer", base: harness.base, cookie: harness.cookie).0.statusCode, 204)
        let preview = try request("api/file?id=\(id.uuidString)&inline=1", base: harness.base, cookie: harness.cookie)
        XCTAssertEqual(preview.0.statusCode, 200)
        XCTAssertEqual(preview.0.value(forHTTPHeaderField: "Content-Type"), "text/plain")
        let previewDisposition = try XCTUnwrap(preview.0.value(forHTTPHeaderField: "Content-Disposition"))
        XCTAssertTrue(previewDisposition.hasPrefix("inline"))
        XCTAssertTrue(previewDisposition.contains("filename=\"small.txt\""))
        XCTAssertFalse(previewDisposition.contains("filename=\"download\""))
    }

    func testFixedPortCannotSilentlyMoveToAnotherListener() throws {
        let harness = try makeHarness()
        defer { harness.server.stop(); try? FileManager.default.removeItem(at: harness.root) }
        let port = try XCTUnwrap(harness.base.port.flatMap(UInt16.init(exactly:)))
        let second = HTTPServer(ip: "127.0.0.1", token: "012345", sharedDirectory: harness.shared, receivedDirectory: harness.received, maxBytes: 1024)
        defer { second.stop() }
        let failed = expectation(description: "Port is still in use")
        second.onReady = { _ in XCTFail("Must not share or migrate the bookmarked port"); failed.fulfill() }
        second.onFailure = { message in
            XCTAssertTrue(message.contains(String(port)))
            failed.fulfill()
        }
        second.start(fixedPort: port)
        wait(for: [failed], timeout: 5)
        XCTAssertEqual(try request("api/offer", base: harness.base, cookie: harness.cookie).0.statusCode, 204)
    }

    func testSavedCodeSurvivesRestartWithoutReusingSessions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let codes = TransferCodeStore(root: root)
        try codes.save("000042")
        let first = try makeHarness(code: XCTUnwrap(codes.loadOrCreate()))
        defer { try? FileManager.default.removeItem(at: first.root) }
        first.server.stop()

        let second = try makeHarness(code: XCTUnwrap(TransferCodeStore(root: root).loadOrCreate()))
        defer { second.server.stop(); try? FileManager.default.removeItem(at: second.root) }
        XCTAssertEqual(try request("api/offer", base: second.base, cookie: first.cookie).0.statusCode, 401)
        try codes.save("123456")
        second.server.updateConnectionCode("123456")
        XCTAssertEqual(try request("api/pair", base: second.base, method: "POST", code: "000042").0.statusCode, 403)
        XCTAssertEqual(try request("api/pair", base: second.base, method: "POST", code: "123456").0.statusCode, 204)
        XCTAssertEqual(try request("api/offer", base: second.base, cookie: second.cookie).0.statusCode, 204)
        let third = try makeHarness(code: XCTUnwrap(codes.loadOrCreate()))
        defer { third.server.stop(); try? FileManager.default.removeItem(at: third.root) }
        XCTAssertEqual(try request("api/pair", base: third.base, method: "POST", code: "000042").0.statusCode, 403)
    }

    func testBookmarkRequiresPairingAndNeverAcceptsURLCredentials() throws {
        let harness = try makeHarness()
        defer { harness.server.stop(); try? FileManager.default.removeItem(at: harness.root) }
        for path in ["/", "/?t=012345"] {
            let page = try request(path, base: harness.base)
            XCTAssertEqual(page.0.statusCode, 200)
            XCTAssertNil(page.0.value(forHTTPHeaderField: "Set-Cookie"))
            let html = try XCTUnwrap(String(data: page.1, encoding: .utf8))
            XCTAssertTrue(html.contains("输入连接码"))
            XCTAssertFalse(html.contains("012345"))
            XCTAssertFalse(html.contains("offer-upload"))
        }
        XCTAssertEqual(try request("api/offer", base: harness.base).0.statusCode, 401)
        XCTAssertEqual(try request("api/offer-text", base: harness.base, method: "POST").0.statusCode, 401)
        for _ in 0 ..< 5 {
            XCTAssertEqual(try request("api/pair", base: harness.base, method: "POST", code: "999999").0.statusCode, 403)
        }
        XCTAssertEqual(try request("api/pair", base: harness.base, method: "POST", code: "012345").0.statusCode, 429)
        let page = try request("/", base: harness.base, cookie: harness.cookie)
        let html = try XCTUnwrap(String(data: page.1, encoding: .utf8))
        XCTAssertTrue(html.contains("发送到 Mac"))
        XCTAssertFalse(html.contains("012345"))
        XCTAssertFalse(html.contains("&t="))
        XCTAssertEqual(page.0.value(forHTTPHeaderField: "Cache-Control"), "no-store")
    }

    func testPublicInstallAssetsWorkWithoutPairing() throws {
        let harness = try makeHarness()
        defer { harness.server.stop(); try? FileManager.default.removeItem(at: harness.root) }
        let manifest = try request("/manifest.webmanifest", base: harness.base)
        XCTAssertEqual(manifest.0.statusCode, 200)
        XCTAssertEqual(manifest.0.mimeType, "application/manifest+json")
        XCTAssertNil(manifest.0.value(forHTTPHeaderField: "Set-Cookie"))
        let values = try XCTUnwrap(JSONSerialization.jsonObject(with: manifest.1) as? [String: Any])
        for key in ["start_url", "id", "scope"] {
            XCTAssertEqual(values[key] as? String, "/")
        }
        XCTAssertEqual(values["display"] as? String, "standalone")
        let icons = try XCTUnwrap(values["icons"] as? [[String: String]])
        XCTAssertTrue(icons.contains { $0["sizes"] == "192x192" })
        XCTAssertTrue(icons.contains { $0["sizes"] == "512x512" })
        for size in [180, 192, 512] {
            let icon = try request("/icon-\(size).png", base: harness.base)
            XCTAssertEqual(icon.0.mimeType, "image/png")
            let source = try XCTUnwrap(CGImageSourceCreateWithData(icon.1 as CFData, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(image.width, size)
            XCTAssertEqual(image.height, size)
        }
        let worker = try request("/sw.js", base: harness.base)
        XCTAssertEqual(worker.0.mimeType, "text/javascript")
        let script = try XCTUnwrap(String(data: worker.1, encoding: .utf8))
        XCTAssertTrue(script.contains("重新连接"))
        XCTAssertFalse(script.contains("caches."))
        XCTAssertFalse(script.contains("012345"))
    }

    func testPhoneUploadImmediatelyAcceptsOnlyMatchingFileAndSession() throws {
        let harness = try makeHarness()
        defer { harness.server.stop(); try? FileManager.default.removeItem(at: harness.root) }
        let data = Data("hello-world".utf8)
        let offered = try request("api/offer-upload?name=photo.txt&size=11", base: harness.base, method: "POST", cookie: harness.cookie)
        XCTAssertEqual(offered.0.statusCode, 201)
        let details = try XCTUnwrap(JSONSerialization.jsonObject(with: offered.1) as? [String: String])
        let id = try XCTUnwrap(UUID(uuidString: XCTUnwrap(details["id"])))
        XCTAssertEqual(try status(id, in: harness)["status"] as? String, TransferStatus.accepted.rawValue)
        let other = try request("api/pair", base: harness.base, method: "POST", code: "012345")
        let cookie = try XCTUnwrap(other.0.value(forHTTPHeaderField: "Set-Cookie")?.components(separatedBy: ";").first)
        XCTAssertEqual(try request("api/upload?name=photo.txt&id=\(id)", base: harness.base, method: "PUT", body: data, cookie: cookie).0.statusCode, 404)
        XCTAssertEqual(try request("api/upload?name=other.txt&id=\(id)", base: harness.base, method: "PUT", body: data, cookie: harness.cookie).0.statusCode, 409)
        let uploaded = try request("api/upload?name=photo.txt&id=\(id.uuidString)", base: harness.base, method: "PUT", body: data, cookie: harness.cookie)
        XCTAssertEqual(uploaded.0.statusCode, 201)
        XCTAssertEqual(try Data(contentsOf: harness.received.appendingPathComponent("photo.txt")), data)
        XCTAssertEqual(try status(id, in: harness)["status"] as? String, TransferStatus.completed.rawValue)
        XCTAssertEqual(try request("api/files", base: harness.base, cookie: harness.cookie).0.statusCode, 404)
    }

    func testMissingResourceFailsOfferAndCancellationFreesSingleTaskSlot() throws {
        let harness = try makeHarness()
        defer { harness.server.stop(); try? FileManager.default.removeItem(at: harness.root) }
        let url = harness.shared.appendingPathComponent("gone.bin")
        try Data("file".utf8).write(to: url)
        XCTAssertTrue(offer(harness.server, name: "gone.bin"))
        let offered = try request("api/offer", base: harness.base, cookie: harness.cookie)
        let details = try XCTUnwrap(JSONSerialization.jsonObject(with: offered.1) as? [String: Any])
        let id = try XCTUnwrap(UUID(uuidString: XCTUnwrap(details["id"] as? String)))
        try FileManager.default.removeItem(at: url)
        XCTAssertEqual(try request("api/file?id=\(id.uuidString)", base: harness.base, cookie: harness.cookie).0.statusCode, 410)
        XCTAssertEqual(try status(id, in: harness)["status"] as? String, TransferStatus.failed.rawValue)
        XCTAssertTrue(offer(harness.server, name: "gone.bin") == false)

        let upload = try request("api/offer-upload?name=next.txt&size=4", base: harness.base, method: "POST", cookie: harness.cookie)
        XCTAssertEqual(upload.0.statusCode, 201)
        let uploadDetails = try XCTUnwrap(JSONSerialization.jsonObject(with: upload.1) as? [String: String])
        let uploadID = try XCTUnwrap(UUID(uuidString: XCTUnwrap(uploadDetails["id"])))
        XCTAssertEqual(try request("api/cancel?id=\(uploadID.uuidString)", base: harness.base, method: "POST", cookie: harness.cookie).0.statusCode, 200)
        XCTAssertEqual(try status(uploadID, in: harness)["status"] as? String, TransferStatus.cancelled.rawValue)
        XCTAssertEqual(try request("api/upload?name=next.txt&id=\(uploadID.uuidString)", base: harness.base, method: "PUT", body: Data("test".utf8), cookie: harness.cookie).0.statusCode, 409)
    }

    func testInterruptedPrefixIsRetainedWhenDownloadResumes() throws {
        let harness = try makeHarness()
        defer { harness.server.stop(); try? FileManager.default.removeItem(at: harness.root) }
        let url = harness.shared.appendingPathComponent("file.bin")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let file = try FileHandle(forWritingTo: url)
        let total: Int64 = 75_420_323
        let prefix: Int64 = 4 * 1024 * 1024
        try file.truncate(atOffset: UInt64(total))
        try file.close()
        let server = harness.server
        XCTAssertTrue(offer(server, name: "file.bin"))
        let task = try XCTUnwrap(server.currentDownloadOffer(for: "127.0.0.1"))
        let first = UUID(), second = UUID()
        XCTAssertTrue(server.beginDownload(id: task.id, connectionID: first, name: task.name, total: total, start: 0))
        server.updateDownload(id: task.id, connectionID: first, start: 0, sent: prefix, bytesPerSecond: 1)
        server.abandonDownload(id: task.id, connectionID: first, start: 0, sent: prefix)
        XCTAssertEqual(server.transferRecord(task.id)?.status, .pending)
        XCTAssertTrue(server.beginDownload(id: task.id, connectionID: second, name: task.name, total: total, start: prefix))
        server.updateDownload(id: task.id, connectionID: second, start: prefix, sent: total - prefix, bytesPerSecond: 1)
        server.finishDownload(id: task.id, connectionID: second, start: prefix, length: total - prefix)
        XCTAssertEqual(server.transferRecord(task.id)?.status, .completed)
        XCTAssertEqual(server.transferRecord(task.id)?.done, total)
    }
}

extension HTTPServerTests {
    func testUploadThumbnailIsPrivateToUploadingSession() throws {
        let harness = try makeHarness()
        defer { harness.server.stop(); try? FileManager.default.removeItem(at: harness.root) }
        let data = try XCTUnwrap(TransferWebApp.assets["/icon-180.png"]?.data)
        let offer = try request("api/offer-upload?name=sample.png&size=\(data.count)", base: harness.base, method: "POST", cookie: harness.cookie)
        let details = try XCTUnwrap(JSONSerialization.jsonObject(with: offer.1) as? [String: String])
        let id = try XCTUnwrap(UUID(uuidString: XCTUnwrap(details["id"])))
        let response = try request("api/upload?name=sample.png&id=\(id)", base: harness.base, method: "PUT", body: data, cookie: harness.cookie)
        XCTAssertEqual(response.0.statusCode, 201)
        let path = "api/thumbnail?id=\(id)"
        XCTAssertEqual(try request(path, base: harness.base, cookie: harness.cookie).0.statusCode, 200)
        let other = try request("api/pair", base: harness.base, method: "POST", code: "012345")
        let cookie = try XCTUnwrap(other.0.value(forHTTPHeaderField: "Set-Cookie")?.components(separatedBy: ";").first)
        XCTAssertNotEqual(cookie, harness.cookie)
        XCTAssertEqual(try request(path, base: harness.base, cookie: cookie).0.statusCode, 404)
        XCTAssertEqual(try request("api/file?id=\(id)", base: harness.base, cookie: harness.cookie).0.statusCode, 404)
    }

    func testThumbnailsOnlyForAccessibleCompletedTransfers() throws {
        let harness = try makeHarness()
        defer { harness.server.stop(); try? FileManager.default.removeItem(at: harness.root) }
        let data = try XCTUnwrap(TransferWebApp.assets["/icon-180.png"]?.data)
        let file = harness.shared.appendingPathComponent("small.png")
        try data.write(to: file)
        XCTAssertTrue(offer(harness.server, name: "small.png"))
        let response = try request("api/offer", base: harness.base, cookie: harness.cookie)
        let details = try XCTUnwrap(JSONSerialization.jsonObject(with: response.1) as? [String: Any])
        let id = try XCTUnwrap(details["id"] as? String)
        let path = "api/thumbnail?id=\(id)"
        XCTAssertEqual(try request(path, base: harness.base).0.statusCode, 401)
        XCTAssertEqual(try request(path, base: harness.base, cookie: harness.cookie).0.statusCode, 410)
        XCTAssertEqual(try request("api/file?id=\(id)", base: harness.base, cookie: harness.cookie).1, data)
        let thumbnail = try request(path, base: harness.base, cookie: harness.cookie)
        XCTAssertEqual(thumbnail.0.statusCode, 200)
        XCTAssertEqual(thumbnail.0.value(forHTTPHeaderField: "Content-Type"), "image/png")
        XCTAssertNotNil(CGImageSourceCreateWithData(thumbnail.1 as CFData, nil))
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(try request(path, base: harness.base, cookie: harness.cookie).0.statusCode, 410)
    }
}
