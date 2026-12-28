import Foundation
@testable import LANTransfer
import XCTest

final class TransferEndpointTests: XCTestCase {
    func testPreferredPortAndCleanBookmarkSurviveNewPairingCodes() throws {
        var endpoint = TransferEndpoint(userName: "Studio")
        endpoint.preferredPort = 53321
        XCTAssertEqual(endpoint.candidates.first, 53321)
        XCTAssertEqual(Set(endpoint.candidates), Set(TransferEndpoint.ports))
        XCTAssertEqual(endpoint.candidates.count, TransferEndpoint.ports.count)
        let ip = "192.168.0.32"
        let bookmark = try XCTUnwrap(URL(string: endpoint.address(ip: ip, port: 53321)))
        XCTAssertEqual(bookmark.absoluteString, "http://studio.jarvis.local:53321/")
        XCTAssertNil(bookmark.query)
        XCTAssertNil(bookmark.fragment)
        XCTAssertEqual(endpoint.address(ip: "10.0.0.1", port: 53321), bookmark.absoluteString)
        XCTAssertEqual(endpoint.address(ip: ip, port: 53321, useIP: true), "http://192.168.0.32:53321/")
        endpoint.preferredPort = 0
        XCTAssertEqual(endpoint.candidates.first, 53317)
    }

    func testAccountShortNameIsOneStableDNSLabel() {
        XCTAssertEqual(TransferEndpoint(userName: "Alice").localName, "alice.jarvis.local")
        XCTAssertEqual(TransferEndpoint(userName: "Alice_J.Smith").localName, "alice-j-smith.jarvis.local")
        XCTAssertEqual(TransferEndpoint(userName: "-User-1-").localName, "user-1.jarvis.local")
        XCTAssertEqual(TransferEndpoint().localName, TransferEndpoint(userName: NSUserName()).localName)
        for name in ["", "---", "._", String(repeating: "x", count: 64)] {
            let endpoint = TransferEndpoint(userName: name)
            XCTAssertNil(endpoint.localName)
            XCTAssertEqual(endpoint.address(ip: "10.0.0.5", port: 53317), "http://10.0.0.5:53317/")
        }
    }

    @MainActor
    func testMissingInterfaceDoesNotAdvertiseOnAllNetworks() {
        var result: TransferLocalDomain.Result?
        let publication = TransferLocalDomain(endpoint: TransferEndpoint(userName: "tester"), network: NetworkAddress(ip: "10.0.0.5", interfaceIndex: 0)) {
            result = $0
        }
        XCTAssertEqual(result, .unavailable)
        publication.stop()
    }

    func testLocalDomainSurvivesIPChangeWithoutBroadeningHostOrOrigin() {
        let endpoint = TransferEndpoint(userName: "Studio")
        let name = "studio.jarvis.local:53317"
        let headers = ["host": name.uppercased(), "origin": "http://" + name]
        XCTAssertTrue(endpoint.accepts(headers, ip: "192.168.0.1"))
        XCTAssertTrue(endpoint.accepts(headers, ip: "10.0.0.5"))
        XCTAssertFalse(endpoint.accepts(["host": "192.168.0.1:53317"], ip: "10.0.0.5"))
        XCTAssertFalse(endpoint.accepts(["host": "jarvis.local:53317"], ip: "10.0.0.5"))
        XCTAssertFalse(endpoint.accepts(["host": "other.jarvis.local:53317"], ip: "10.0.0.5"))
        XCTAssertFalse(endpoint.accepts(["host": "other.local:53317"], ip: "10.0.0.5"))
        XCTAssertFalse(endpoint.accepts(["host": "studio.jarvis.local:53318"], ip: "10.0.0.5"))
        XCTAssertFalse(endpoint.accepts(["host": name, "origin": "http://10.0.0.5:53317"], ip: "10.0.0.5"))
    }

    func testEndpointRestrictsOriginsAndSeparatesCookiesByPort() {
        var endpoint = TransferEndpoint(userName: "Studio")
        let ip = "192.168.0.32"
        let host = ip + ":53317"
        XCTAssertTrue(endpoint.accepts(["host": host, "origin": "http://" + host], ip: ip))
        XCTAssertFalse(endpoint.accepts(["host": host, "origin": "http://example.org"], ip: ip))
        XCTAssertFalse(endpoint.accepts(["host": "example.org:53317"], ip: ip))
        let headers = ["cookie": "lan_session_53317=first; lan_session_53318=second"]
        XCTAssertEqual(endpoint.sessionID(in: headers), "first")
        endpoint.preferredPort = 53318
        XCTAssertEqual(endpoint.sessionID(in: headers), "second")
    }

    func testPairingCooldownIsPerDeviceAndExpires() {
        var attempts = PairingAttempts(code: "012345")
        for _ in 0 ..< 5 {
            XCTAssertEqual(attempts.authorize("wrong", client: "first", now: 1), 403)
        }
        attempts.code = "004200"
        XCTAssertEqual(attempts.authorize("004200", client: "first", now: 59), 429)
        XCTAssertEqual(attempts.authorize("004200", client: "second", now: 59), 200)
        XCTAssertEqual(attempts.authorize("004200", client: "first", now: 61), 200)
    }

    func testInvalidTLSInputsAreRejected() {
        XCTAssertThrowsError(try TransferTLS(host: "https://my.mac:1234", pkcs12: Data(), password: ""))
        XCTAssertThrowsError(try TransferTLS(host: "example.org", pkcs12: Data(), password: ""))
    }
}
