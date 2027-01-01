import Foundation
@testable import LANTransfer
import XCTest

final class HTTPRequestTests: XCTestCase {
    func testHeaderNamesAreCaseInsensitiveAndFirstQueryValueWins() throws {
        let data = Data("GET /api/file?id=first&id=second HTTP/1.1\r\nRange: bytes=1-3  ".utf8)
        let request = try HTTPRequestHead.parse(data)
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.components.path, "/api/file")
        XCTAssertEqual(request.query["id"], "first")
        XCTAssertEqual(request.headers["range"], "bytes=1-3")
    }

    func testDuplicateAndMalformedHeadersAreRejected() {
        for header in ["Content-Length: 4\r\ncontent-length: 5", "Invalid"] {
            let data = Data("PUT /api/upload HTTP/1.1\r\n\(header)".utf8)
            XCTAssertThrowsError(try HTTPRequestHead.parse(data))
        }
        XCTAssertThrowsError(try HTTPRequestHead.parse(Data([0xFF])))
    }

    func testDownloadRangesClampToLastByte() {
        XCTAssertEqual(HTTPDownloadRange.parse("bytes=2-5", total: 8), HTTPDownloadRange(start: 2, end: 5))
        XCTAssertEqual(HTTPDownloadRange.parse("bytes=2-", total: 8), HTTPDownloadRange(start: 2, end: 7))
        XCTAssertEqual(HTTPDownloadRange.parse("bytes=2-12", total: 8), HTTPDownloadRange(start: 2, end: 7))
        XCTAssertEqual(HTTPDownloadRange.parse("bytes=-2", total: 8), HTTPDownloadRange(start: 6, end: 7))
        XCTAssertEqual(HTTPDownloadRange.parse("bytes=-12", total: 8), HTTPDownloadRange(start: 0, end: 7))
    }

    func testInvalidAndMultipleRangesAreRejected() {
        for range in ["bytes=-", "bytes=-0", "bytes=3-2", "bytes=0-1,3-5", "bits=2-3", "bytes=x-4"] {
            XCTAssertNil(HTTPDownloadRange.parse(range, total: 8), range)
        }
    }
}
