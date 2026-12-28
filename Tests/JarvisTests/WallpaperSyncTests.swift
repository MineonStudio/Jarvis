import AppKit
@testable import Jarvis
import XCTest

@MainActor
final class WallpaperSyncTests: XCTestCase {
    private typealias Record = [String: Any]

    private func fixture() throws -> Data {
        let previous: Record = ["Type": "linked", "Linked": ["Content": ["Shuffle": "random"]]]
        return try encode([
            "AllSpacesAndDisplays": "$null", "SystemDefault": previous,
            "Displays": ["screen-1": previous],
            "Spaces": ["inactive": ["Default": previous, "Displays": ["screen-2": previous]]],
            "Extra": "keep"
        ])
    }

    private func encode(_ record: Record) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
    }

    private func decode(_ data: Data) throws -> Record {
        try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? Record)
    }

    private func temporaryIndex() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let index = directory.appendingPathComponent("Index.plist")
        try fixture().write(to: index)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return index
    }

    func testSynchronizedImageReplacesOverridesAndUsesSharedDesktopAndIdle() throws {
        let image = URL(fileURLWithPath: "/tmp/壁纸 #1.jpg")
        let data = try WallpaperIndex(data: fixture()).synchronized(to: image)
        let output = try decode(data)
        XCTAssertEqual(output["Extra"] as? String, "keep")
        XCTAssertTrue(try XCTUnwrap(output["Spaces"] as? Record).isEmpty)
        XCTAssertTrue(try XCTUnwrap(output["Displays"] as? Record).isEmpty)
        for scope in ["SystemDefault", "AllSpacesAndDisplays"] {
            let shared = try XCTUnwrap(output[scope] as? Record)
            XCTAssertNil(shared["Linked"])
            XCTAssertEqual(shared["Type"] as? String, "individual")
            for key in ["Desktop", "Idle"] {
                let section = try XCTUnwrap(shared[key] as? Record)
                let content = try XCTUnwrap(section["Content"] as? Record)
                let choices = try XCTUnwrap(content["Choices"] as? [Record])
                XCTAssertEqual(choices.count, 1)
                let choice = try XCTUnwrap(choices.first)
                XCTAssertEqual(choice["Provider"] as? String, "com.apple.wallpaper.choice.image")
                let config = try decode(XCTUnwrap(choice["Configuration"] as? Data))
                XCTAssertEqual(config["type"] as? String, "imageFile")
                XCTAssertEqual(config["url"] as? [String: String], ["relative": image.absoluteString])
            }
        }
        XCTAssertTrue(try WallpaperIndex(data: data).matches(image))
        XCTAssertFalse(try WallpaperIndex(data: data).matches(URL(fileURLWithPath: "/tmp/other.png")))
    }

    func testStaleIdleOrSpaceOverrideCannotPassVerification() throws {
        let image = URL(fileURLWithPath: "/tmp/one.png")
        let index = try WallpaperIndex(data: fixture())
        var root = try decode(index.synchronized(to: image))
        let old = try decode(index.synchronized(to: URL(fileURLWithPath: "/tmp/old.png")))
        var shared = try XCTUnwrap(root["AllSpacesAndDisplays"] as? Record)
        let previous = try XCTUnwrap(old["AllSpacesAndDisplays"] as? Record)
        shared["Idle"] = previous["Idle"]
        root["AllSpacesAndDisplays"] = shared
        XCTAssertFalse(try WallpaperIndex(data: encode(root)).matches(image))
        root["AllSpacesAndDisplays"] = root["SystemDefault"]
        root["Spaces"] = ["hidden": ["Default": previous]]
        XCTAssertFalse(try WallpaperIndex(data: encode(root)).matches(image))
    }

    func testServiceAdoptsStableCopyWithoutCallingPerDisplaySetter() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Requires a display") }
        let index = try temporaryIndex()
        let original = try Data(contentsOf: index)
        let dir = index.deletingLastPathComponent()
        let source = dir.appendingPathComponent("test.png")
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: source)
        var actual: URL?
        var reloads = 0
        let sync = WallpaperSync(indexURL: index, reload: {
            reloads += 1
            actual = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                .first { $0.lastPathComponent.hasPrefix("wallpaper-") }
        }, pause: {})
        let service = WallpaperSystemService(
            desktopWallpaperService: DesktopWallpaperService(
                getImage: { _ in actual }, setImage: { _, _, _ in XCTFail("Do not split a shared setting") }
            ),
            stableWallpaperDirectoryURL: dir, sync: sync
        )
        try await service.apply(imageURL: source, target: .both)
        try await service.apply(imageURL: source, target: .both)
        XCTAssertEqual(reloads, 1)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("previous-wallpaper.plist")), original)
        try FileManager.default.removeItem(at: source)
        let stable = try XCTUnwrap(actual)
        XCTAssertTrue(FileManager.default.fileExists(atPath: stable.path))
        XCTAssertTrue(try WallpaperIndex(data: Data(contentsOf: index)).matches(stable))
    }

    func testUnconfirmedDesktopRollsBackBeforeReportingFailure() async throws {
        let index = try temporaryIndex()
        let original = try Data(contentsOf: index)
        var reloads = 0
        let sync = WallpaperSync(indexURL: index, reload: { reloads += 1 }, pause: {})
        do {
            try await sync.apply(index.appendingPathExtension("jpg")) { false }
            XCTFail("Mismatched desktop must not succeed")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("系统未确认"))
        }
        XCTAssertEqual(reloads, 2)
        XCTAssertEqual(try Data(contentsOf: index), original)
    }

    func testConcurrentSystemChoiceIsNeverOverwrittenDuringRollback() async throws {
        let index = try temporaryIndex()
        let other = try WallpaperIndex(data: fixture()).synchronized(to: URL(fileURLWithPath: "/tmp/other.jpg"))
        let sync = WallpaperSync(indexURL: index, reload: { try other.write(to: index) }, pause: {})
        do {
            try await sync.apply(index.appendingPathExtension("jpg")) { true }
            XCTFail("Changed configuration must not succeed")
        } catch {
            XCTAssertEqual(try Data(contentsOf: index), other)
        }
    }

    func testFailedReloadRestoresOriginalAndRetriesReload() async throws {
        let index = try temporaryIndex()
        let original = try Data(contentsOf: index)
        var reloads = 0
        let sync = WallpaperSync(indexURL: index, reload: {
            reloads += 1
            if reloads == 1 {
                throw DesktopWallpaperServiceError.failed("refresh")
            }
        }, pause: {})
        do {
            try await sync.apply(index.appendingPathExtension("jpg")) { true }
            XCTFail("Agent refresh failed")
        } catch {
            XCTAssertEqual(error as? DesktopWallpaperServiceError, .failed("refresh"))
        }
        XCTAssertEqual(reloads, 2)
        XCTAssertEqual(try Data(contentsOf: index), original)
    }

    func testVerificationNeedsConsecutiveMatches() async throws {
        let index = try temporaryIndex()
        let sync = WallpaperSync(indexURL: index, reload: {}, pause: {})
        var reads = 0
        try await sync.apply(index.appendingPathExtension("jpg")) {
            reads += 1
            return reads != 2
        }
        XCTAssertEqual(reads, 5)
    }

    func testCancelledApplyRestoresOriginal() async throws {
        let index = try temporaryIndex()
        let original = try Data(contentsOf: index)
        let sync = WallpaperSync(indexURL: index, reload: {}, pause: { throw CancellationError() })
        do {
            try await sync.apply(index.appendingPathExtension("jpg")) { true }
            XCTFail("Cancelled operation must not succeed")
        } catch is CancellationError {
            XCTAssertEqual(try Data(contentsOf: index), original)
        }
    }

    func testUnknownStoreIsNotModified() async throws {
        let index = try temporaryIndex()
        let unknown = try encode(["NewFormat": "unsupported"])
        try unknown.write(to: index)
        let sync = WallpaperSync(indexURL: index, reload: { XCTFail("Must not refresh") }, pause: {})
        do {
            try await sync.apply(index.appendingPathExtension("jpg")) { true }
            XCTFail("Unsupported store must not succeed")
        } catch {
            XCTAssertEqual(try Data(contentsOf: index), unknown)
        }
    }
}
