import CoreGraphics
import Foundation
@testable import LANTransfer
import XCTest

final class TransferPreviewTests: XCTestCase {
    func testPreviewRequiresCompletedUnchangedRegularFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("example.png")
        let data = try XCTUnwrap(TransferWebApp.assets["/icon-180.png"]?.data)
        try data.write(to: url)
        var transfer = Transfer(id: UUID(), name: "example.png", direction: .download, total: Int64(data.count), resourceURL: url)
        for status in [TransferStatus.active, .cancelled, .failed, .pending, .accepted] {
            transfer.status = status
            XCTAssertNil(transfer.previewURL)
        }
        transfer.status = .completed
        XCTAssertEqual(transfer.previewURL, url)
        try Data("changed".utf8).write(to: url)
        XCTAssertNil(transfer.previewURL)
        try FileManager.default.removeItem(at: url)
        XCTAssertNil(transfer.previewURL)
        let target = dir.appendingPathComponent("other.png")
        try data.write(to: target)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
        XCTAssertNil(transfer.previewURL)
    }

    func testThumbnailsAndPreviewContent() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try XCTUnwrap(TransferWebApp.assets["/icon-180.png"]?.data).write(to: url)
        let image = await TransferPreview.thumbnail(url, kind: .image)
        XCTAssertEqual(image?.width, 180)
        try Data("欢迎".utf8).write(to: url)
        guard case let .excerpt(value) = await TransferPreview.load(url, kind: .text) else { return XCTFail("Missing text preview") }
        XCTAssertEqual(value, "欢迎")
        let invalid = await TransferPreview.load(url, kind: .image)
        XCTAssertNil(invalid)
        var rect = CGRect(x: 0, y: 0, width: 1200, height: 600)
        let pdf = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &rect, nil))
        pdf.beginPDFPage(nil)
        pdf.fill(rect)
        pdf.endPDFPage()
        pdf.closePDF()
        let page = await TransferPreview.thumbnail(url, kind: .pdf)
        XCTAssertEqual(page?.width, 512)
        XCTAssertEqual(page?.height, 256)
    }

    func testKindsKeepMessagesAndArchivesSeparate() {
        XCTAssertEqual(TransferPreviewKind(name: "photo.HEIC"), .image)
        XCTAssertEqual(TransferPreviewKind(name: "clip.mp4"), .video)
        XCTAssertEqual(TransferPreviewKind(name: "audio.m4a"), .audio)
        XCTAssertEqual(TransferPreviewKind(name: "notes.txt"), .text)
        XCTAssertEqual(TransferPreviewKind(name: "guide.pdf"), .pdf)
        XCTAssertNil(TransferPreviewKind(name: "backup.zip"))
        XCTAssertNil(Transfer(id: UUID(), name: "text.txt", direction: .upload, total: 1, textContent: "a").previewKind)
    }
}
