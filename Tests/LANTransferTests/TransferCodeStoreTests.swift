import Foundation
@testable import LANTransfer
import XCTest

final class TransferCodeStoreTests: XCTestCase {
    private func temporaryRoot() -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    @MainActor
    func testDefaultCodeIsCreatedOnceAndEditableAcrossRestarts() throws {
        let root = temporaryRoot()
        let first = ShareStore(rootDirectory: root)
        let original = try XCTUnwrap(first.codeStore.loadOrCreate())
        XCTAssertTrue(TransferCodeStore.isValid(original))
        let second = ShareStore(rootDirectory: root)
        XCTAssertEqual(try second.codeStore.loadOrCreate(), original)
        XCTAssertTrue(second.transfers.isEmpty)
        try second.saveConnectionCode("001234")
        XCTAssertEqual(second.connectionCode, "001234")
        XCTAssertFalse(second.usesTemporaryCode)
        XCTAssertEqual(try first.codeStore.loadOrCreate(), "001234")
        XCTAssertThrowsError(try second.saveConnectionCode("1234"))
        XCTAssertEqual(second.connectionCode, "001234")
        XCTAssertEqual(try first.codeStore.loadOrCreate(), "001234")
    }

    @MainActor
    func testTemporaryModeIsExplicitAndEditingRestoresFixedMode() throws {
        let root = temporaryRoot()
        let store = ShareStore(rootDirectory: root)
        try store.saveConnectionCode("012345")
        try store.saveConnectionCode(nil)
        XCTAssertTrue(store.usesTemporaryCode)
        XCTAssertTrue(TransferCodeStore.isValid(store.connectionCode))
        XCTAssertNil(try TransferCodeStore(root: root).loadOrCreate())
        let code = store.connectionCode
        try store.saveConnectionCode(code)
        XCTAssertFalse(store.usesTemporaryCode)
        XCTAssertEqual(try TransferCodeStore(root: root).loadOrCreate(), code)
    }

    @MainActor
    func testFailedWriteKeepsCurrentCodeAndDoesNotFollowRedirectedDirectory() throws {
        let root = temporaryRoot()
        let store = ShareStore(rootDirectory: root)
        try store.saveConnectionCode("001234")
        let directory = store.codeStore.fileURL.deletingLastPathComponent()
        let backup = root.appendingPathComponent("backup", isDirectory: true)
        try FileManager.default.moveItem(at: directory, to: backup)
        try FileManager.default.createSymbolicLink(at: directory, withDestinationURL: backup)
        XCTAssertThrowsError(try store.saveConnectionCode("654321"))
        XCTAssertEqual(store.connectionCode, "001234")
        XCTAssertEqual(try String(contentsOf: backup.appendingPathComponent("connection-code"), encoding: .utf8), "001234")
    }

    func testOnlySixASCIIDigitsCanReplaceSavedCode() throws {
        let codes = TransferCodeStore(root: temporaryRoot())
        try codes.save("000012")
        for invalid in ["", "12345", "1234567", "１２３４５６", "12 456", "12a456", "12345\n"] {
            XCTAssertThrowsError(try codes.save(invalid))
            XCTAssertEqual(try codes.loadOrCreate(), "000012")
        }
    }

    func testCorruptionDoesNotSilentlySwitchToRandom() throws {
        let codes = TransferCodeStore(root: temporaryRoot())
        try codes.save("012345")
        try Data("invalid".utf8).write(to: codes.fileURL)
        XCTAssertThrowsError(try codes.loadOrCreate())
        try codes.save("654321")
        XCTAssertEqual(try codes.loadOrCreate(), "654321")
    }

    func testPrivateDirectoryAndFilePermissionsOnReplacement() throws {
        let codes = TransferCodeStore(root: temporaryRoot())
        for code in ["123456", "000042"] {
            try codes.save(code)
            let directory = codes.fileURL.deletingLastPathComponent()
            let fileAttrs = try FileManager.default.attributesOfItem(atPath: codes.fileURL.path)
            let dirAttrs = try FileManager.default.attributesOfItem(atPath: directory.path)
            XCTAssertEqual(fileAttrs[.posixPermissions] as? Int, 0o600)
            XCTAssertEqual(dirAttrs[.posixPermissions] as? Int, 0o700)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [codes.fileURL.lastPathComponent])
        }
    }
}
