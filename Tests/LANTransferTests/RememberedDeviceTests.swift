import Foundation
@testable import LANTransfer
import XCTest

final class RememberedDeviceTests: XCTestCase {
    private let code = "001234"
    private let client = "192.168.0.9"

    private func makeStore() throws -> TransferCodeStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = TransferCodeStore(root: root)
        try store.save(code)
        return store
    }

    private func makeServer(_ store: TransferCodeStore?) -> HTTPServer {
        let server = HTTPServer(ip: "127.0.0.1", token: code, sharedDirectory: .temporaryDirectory, receivedDirectory: .temporaryDirectory, maxBytes: 1024)
        server.codeStore = store
        return server
    }

    private func cookie(_ name: String, from result: PairingResponse) throws -> String {
        let header = try XCTUnwrap(result.headers.first { $0.hasPrefix("Set-Cookie: " + name + "=") })
        return String(header.dropFirst("Set-Cookie: ".count).prefix { $0 != ";" })
    }

    func testDeviceSurvivesRelaunchAndIPChangeButCannotDirectlyAccessFiles() throws {
        let store = try makeStore()
        let first = makeServer(store)
        let result = first.pair(headers: ["x-jarvis-code": code, "x-jarvis-remember": "1"], client: client)
        XCTAssertEqual(result.status, 204)
        let name = first.endpoint.deviceCookieName
        let device = try cookie(name, from: result)
        let header = try XCTUnwrap(result.headers.first { $0.contains(name) })
        for flag in ["HttpOnly", "SameSite=Strict", "Path=/api/pair", "Max-Age=7776000"] {
            XCTAssertTrue(header.contains(flag))
        }
        let root = store.fileURL.deletingLastPathComponent().deletingLastPathComponent()
        let relaunched = makeServer(TransferCodeStore(root: root))
        let otherIP = "192.168.0.10"
        let resume = ["cookie": device, "x-jarvis-action": "resume"]
        XCTAssertNil(relaunched.session(for: resume, clientIP: otherIP))
        let response = relaunched.pair(headers: resume, client: otherIP)
        XCTAssertEqual(response.status, 204)
        let session = try cookie(relaunched.endpoint.cookieName, from: response)
        XCTAssertNotNil(relaunched.session(for: ["cookie": session], clientIP: otherIP))
        XCTAssertNil(relaunched.session(for: ["cookie": session], clientIP: client))
        let logout = relaunched.pair(headers: ["x-jarvis-action": "forget", "cookie": device + "; " + session], client: otherIP)
        XCTAssertEqual(logout.headers.filter { $0.contains("Max-Age=0") }.count, 2)
        XCTAssertNil(relaunched.session(for: ["cookie": session], clientIP: otherIP))
        XCTAssertEqual(first.pair(headers: resume, client: client).status, 401)
    }

    func testRotationExpiryRevocationAndCodeChanges() throws {
        let store = try makeStore()
        let now = Date()
        let first = try store.remember(code: code, replacing: nil, now: now)
        let second = try store.remember(code: code, replacing: nil, now: now)
        XCTAssertFalse(try String(contentsOf: store.fileURL, encoding: .utf8).contains(first))
        XCTAssertTrue(store.recognizes(first, code: code, now: now))
        XCTAssertFalse(store.recognizes(first, code: code, now: now.addingTimeInterval(TimeInterval(TransferCodeStore.deviceLifetime))))
        let replacement = try store.remember(code: code, replacing: first)
        XCTAssertFalse(store.recognizes(first, code: code))
        XCTAssertTrue(store.recognizes(second, code: code))
        XCTAssertTrue(store.recognizes(replacement, code: code))
        try store.save("999999")
        XCTAssertThrowsError(try store.remember(code: code, replacing: nil))
        try store.save(code)
        XCTAssertFalse(store.recognizes(replacement, code: code))
        XCTAssertFalse(store.recognizes(second, code: code))
        let renewed = try store.remember(code: code, replacing: nil)
        try store.save(nil)
        XCTAssertFalse(store.recognizes(renewed, code: code))
    }

    func testRememberRequiresCorrectPermanentCodeAndConsent() throws {
        let server = try makeServer(makeStore())
        let forged = ["x-jarvis-action": "resume", "cookie": server.endpoint.deviceCookieName + "=invalid"]
        for _ in 0 ..< 8 {
            XCTAssertEqual(server.pair(headers: forged, client: client).status, 401)
        }
        let wrong = server.pair(headers: ["x-jarvis-code": "999999", "x-jarvis-remember": "1"], client: client)
        XCTAssertEqual(wrong.status, 403)
        XCTAssertFalse(wrong.headers.contains { $0.contains("Set-Cookie") })
        let once = server.pair(headers: ["x-jarvis-code": code, "x-jarvis-remember": "0"], client: client)
        XCTAssertEqual(once.status, 204)
        XCTAssertFalse(once.headers.contains { $0.contains("Max-Age") })
        let temporary = makeServer(nil)
        let sessionOnly = temporary.pair(headers: ["x-jarvis-code": code, "x-jarvis-remember": "1"], client: client)
        XCTAssertEqual(sessionOnly.status, 204)
        XCTAssertFalse(sessionOnly.headers.contains { $0.contains("Max-Age") })
    }
}
