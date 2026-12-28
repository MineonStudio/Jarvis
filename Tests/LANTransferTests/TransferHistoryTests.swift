import AppKit
import Foundation
@testable import LANTransfer
import XCTest

final class TransferHistoryTests: XCTestCase {
    func testSearchNavigatesWithoutFilteringMessages() {
        let active = Transfer(id: UUID(), name: "clip.mp4", direction: .download, total: 10)
        let file = Transfer(id: UUID(), name: "Notes.PDF", direction: .upload, total: 3, status: .completed, targetDeviceIP: "192.168.0.31")
        let text = Transfer(id: UUID(), name: "文本", direction: .download, total: 8, status: .failed, textContent: "会议 Notes")
        let transfers = [file, active, text]
        var search = TransferSearch()
        search.query = "  notes  "
        let chat = TransferListContent(transfers, search: search)
        XCTAssertEqual(chat.messages.map(\.id), [text.id, file.id, active.id])
        XCTAssertEqual(chat.matches, [file.id, text.id])
        XCTAssertEqual(chat.target, file.id)
        search.advance(by: -1)
        XCTAssertEqual(TransferListContent(transfers, search: search).target, text.id)
        search.advance()
        XCTAssertEqual(TransferListContent(transfers, search: search).target, file.id)
        search.query = ".31"
        XCTAssertEqual(TransferListContent(transfers, search: search).matches, [file.id])
        search.query = "会议"
        XCTAssertEqual(TransferListContent(transfers, search: search).matches, [text.id])
        search.query = "clip"
        XCTAssertEqual(TransferListContent(transfers, search: search).target, active.id)
        search.query = "空结果"
        XCTAssertNil(TransferListContent(transfers, search: search).target)
    }

    func testChatUsesLocalDayAndTwentyFourHourTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3600))
        let midnight = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        let before = midnight.addingTimeInterval(-60)
        XCTAssertEqual(TransferChatTime.dayLabel(midnight, now: midnight, calendar: calendar), "1月1日")
        XCTAssertEqual(TransferChatTime.dayLabel(before, now: midnight, calendar: calendar), "2025年12月31日")
        XCTAssertEqual(TransferChatTime.clock(midnight, calendar: calendar), "00:00")
        XCTAssertEqual(TransferChatTime.clock(before, calendar: calendar), "23:59")
    }

    func testHistorySupportsDatedAndUndatedRecords() throws {
        let item = Transfer(id: UUID(), name: "file", direction: .download, total: 12)
        let data = try JSONEncoder().encode(item)
        let restored = try JSONDecoder().decode(Transfer.self, from: data)
        XCTAssertEqual(restored.createdAt, item.createdAt)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy.removeValue(forKey: "createdAt")
        let oldRecord = try JSONDecoder().decode(Transfer.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertNil(oldRecord.createdAt)
    }

    @MainActor
    func testRestoresSavedResourcesAndEndsInterruptedTask() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("saved.txt")
        try Data("saved".utf8).write(to: file)
        var completed = Transfer(id: UUID(), name: "saved.txt", direction: .upload, total: 5)
        completed.done = 5
        completed.status = .completed
        completed.resourceURL = file
        var interrupted = Transfer(id: UUID(), name: "pending.txt", direction: .download, total: 10)
        interrupted.status = .pending
        try JSONEncoder().encode([completed, interrupted]).write(to: root.appendingPathComponent("transfers.json"))

        let store = ShareStore(rootDirectory: root)
        XCTAssertEqual(store.transfers.count, 2)
        XCTAssertEqual(store.transfers[0].resourceURL, file)
        XCTAssertEqual(store.transfers[0].status, .completed)
        XCTAssertEqual(store.transfers[1].status, .failed)
        XCTAssertEqual(store.transfers[1].detail, "传输已中断")
    }

    @MainActor
    func testAdoptsExistingFilesIntoMacTaskHistory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let shared = root.appendingPathComponent("共享")
        let received = root.appendingPathComponent("接收")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: received, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sentFile = shared.appendingPathComponent("sent.txt")
        let receivedFile = received.appendingPathComponent("received.txt")
        try Data("sent".utf8).write(to: sentFile)
        try Data("received".utf8).write(to: receivedFile)

        let store = ShareStore(rootDirectory: root)
        XCTAssertEqual(store.transfers.count, 2)
        XCTAssertTrue(store.transfers.contains {
            $0.resourceURL?.resolvingSymlinksInPath() == sentFile.resolvingSymlinksInPath()
                && $0.direction == .download && $0.status == .completed && $0.detail == "历史文件"
        })
        XCTAssertTrue(store.transfers.contains {
            $0.resourceURL?.resolvingSymlinksInPath() == receivedFile.resolvingSymlinksInPath()
                && $0.direction == .upload && $0.status == .completed && $0.detail == "历史文件"
        })
        let persisted = try JSONDecoder().decode([Transfer].self, from: Data(contentsOf: root.appendingPathComponent("transfers.json")))
        XCTAssertEqual(persisted.count, 2)
        XCTAssertEqual(ShareStore(rootDirectory: root).transfers.count, 2)
    }

    @MainActor
    func testDeleteRemovesTaskAndManagedSourceFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let shared = root.appendingPathComponent("共享")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = shared.appendingPathComponent("photo.png")
        try Data("image".utf8).write(to: file)
        var saved = Transfer(id: UUID(), name: "photo.png", direction: .download, total: 5)
        saved.done = 5
        saved.status = .completed
        saved.resourceURL = file
        try JSONEncoder().encode([saved]).write(to: root.appendingPathComponent("transfers.json"))

        let store = ShareStore(rootDirectory: root)
        XCTAssertEqual(store.transfers.count, 1)
        store.delete(saved.id)
        XCTAssertTrue(store.transfers.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let persisted = try JSONDecoder().decode([Transfer].self, from: Data(contentsOf: root.appendingPathComponent("transfers.json")))
        XCTAssertTrue(persisted.isEmpty)
    }

    @MainActor
    func testDeleteLeavesFilesOutsideManagedDirectories() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-keep.txt")
        try Data("keep".utf8).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        var saved = Transfer(id: UUID(), name: "keep.txt", direction: .upload, total: 4)
        saved.done = 4
        saved.status = .completed
        saved.resourceURL = outside
        try JSONEncoder().encode([saved]).write(to: root.appendingPathComponent("transfers.json"))

        let store = ShareStore(rootDirectory: root)
        store.delete(saved.id)
        XCTAssertTrue(store.transfers.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }

    @MainActor
    func testCopyResourceWritesFileURLToPasteboard() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let shared = root.appendingPathComponent("共享")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = shared.appendingPathComponent("note.txt")
        try Data("copy-me".utf8).write(to: file)
        var saved = Transfer(id: UUID(), name: "note.txt", direction: .download, total: 7)
        saved.done = 7
        saved.status = .completed
        saved.resourceURL = file
        try JSONEncoder().encode([saved]).write(to: root.appendingPathComponent("transfers.json"))

        let store = ShareStore(rootDirectory: root)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(store.copyResource(store.transfers[0], pasteboard: pasteboard))
        let copied = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]
        XCTAssertEqual(
            copied?.first?.resolvingSymlinksInPath(),
            file.resolvingSymlinksInPath()
        )
    }

    func testZeroByteFormatting() {
        XCTAssertTrue(TransferByteCount.string(from: 0).hasPrefix("0"))
        XCTAssertFalse(TransferByteCount.string(from: 0).localizedCaseInsensitiveContains("zero"))
    }
}
