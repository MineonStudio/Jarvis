import AppKit
@testable import Jarvis
import XCTest

extension WallpaperTests {
    func testWallpaperStoreCopiesValidImagesAndRejectsUnsafeMetadata() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-wallpaper-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = WallpaperStore(directoryURL: directory)
        let sourceURL = directory.appendingPathComponent("source.png")
        try makeTestPNG().write(to: sourceURL)

        let item = WallpaperItem(
            id: "wallhaven:test",
            source: .wallhaven,
            sourceID: "test",
            title: "Test wallpaper",
            previewURL: sourceURL,
            originalURL: sourceURL,
            sourcePageURL: nil,
            authorName: nil,
            authorURL: nil,
            width: 4,
            height: 2,
            fileExtension: "png",
            licenseName: nil,
            licenseURL: nil,
            isFavorite: false,
            localFileName: nil
        )
        let savedItem = try store.save(downloadedFileURL: sourceURL, for: item)
        let storedURL = try XCTUnwrap(store.localURL(for: savedItem))

        XCTAssertTrue(FileManager.default.fileExists(atPath: storedURL.path))
        XCTAssertEqual(store.load().map(\.id), [item.id])

        var unsafeItem = savedItem
        unsafeItem.localFileName = "wallpaper-../../outside.png"
        XCTAssertNil(store.localURL(for: unsafeItem))
    }

    func testWallpaperStorePersistsFavoriteWithoutDownloadingIt() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-wallpaper-favorite-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = WallpaperStore(directoryURL: directory)
        let remoteURL = try XCTUnwrap(URL(string: "https://w.wallhaven.cc/test.jpg"))
        let item = WallpaperItem(
            id: "wallhaven:favorite-test",
            source: .wallhaven,
            sourceID: "favorite-test",
            title: "Favorite test",
            previewURL: remoteURL,
            originalURL: remoteURL,
            sourcePageURL: nil,
            authorName: nil,
            authorURL: nil,
            width: 2560,
            height: 1440,
            fileExtension: "jpg",
            licenseName: nil,
            licenseURL: nil,
            isFavorite: true,
            localFileName: nil
        )

        try store.upsert(item)
        XCTAssertTrue(store.load().isEmpty)
        XCTAssertEqual(store.loadFavorites().map(\.id), [item.id])

        var unliked = item
        unliked.isFavorite = false
        try store.upsert(unliked)
        XCTAssertTrue(store.loadFavorites().isEmpty)
    }

    /// 元数据读不出来时必须留证据，不能让随后的 upsert 用一个新数组把它整份覆盖掉。
    func testWallpaperStoreQuarantinesUnreadableMetadataInsteadOfOverwritingIt() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-wallpaper-corrupt-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = WallpaperStore(directoryURL: directory)
        let metadataURL = directory.appendingPathComponent("metadata.json")
        let corruptPayload = Data("{ not json at all".utf8)
        try corruptPayload.write(to: metadataURL)

        XCTAssertTrue(store.loadFavorites().isEmpty)

        // 损坏文件被挪到一边留证，原路径腾空，后续写入不再覆盖未知内容。
        XCTAssertFalse(FileManager.default.fileExists(atPath: metadataURL.path))
        let entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let quarantined = try XCTUnwrap(
            entries.first { $0.lastPathComponent.hasPrefix("metadata.corrupt-") }
        )
        XCTAssertEqual(try Data(contentsOf: quarantined), corruptPayload)

        let remoteURL = try XCTUnwrap(URL(string: "https://w.wallhaven.cc/corrupt-test.jpg"))
        try store.upsert(WallpaperItem(
            id: "wallhaven:corrupt-test",
            source: .wallhaven,
            sourceID: "corrupt-test",
            title: "Corrupt test",
            previewURL: remoteURL,
            originalURL: remoteURL,
            sourcePageURL: nil,
            authorName: nil,
            authorURL: nil,
            width: 2560,
            height: 1440,
            fileExtension: "jpg",
            licenseName: nil,
            licenseURL: nil,
            isFavorite: true,
            localFileName: nil
        ))

        // 收藏照常可用，留证的那份文件也不受影响。
        XCTAssertEqual(store.loadFavorites().map(\.id), ["wallhaven:corrupt-test"])
        XCTAssertEqual(try Data(contentsOf: quarantined), corruptPayload)
    }

    /// 损坏文件挪不动时必须拒绝写入：照常写下去就会把它整份覆盖，正是要修的 bug。
    func testWallpaperStoreRefusesToWriteWhenUnreadableMetadataCannotBeQuarantined() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-wallpaper-quarantine-failure-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let metadataURL = directory.appendingPathComponent("metadata.json")
        let corruptPayload = Data("{ not json at all".utf8)
        try corruptPayload.write(to: metadataURL)

        let store = WallpaperStore(directoryURL: directory, fileManager: MoveFailingFileManager())
        XCTAssertTrue(store.loadFavorites().isEmpty)

        let item = try WallpaperItem(
            id: "wallhaven:unreadable",
            source: .wallhaven,
            sourceID: "unreadable",
            title: "Unreadable",
            previewURL: XCTUnwrap(URL(string: "https://w.wallhaven.cc/unreadable.jpg")),
            originalURL: XCTUnwrap(URL(string: "https://w.wallhaven.cc/unreadable.jpg")),
            sourcePageURL: nil,
            authorName: nil,
            authorURL: nil,
            width: 2560,
            height: 1440,
            fileExtension: "jpg",
            licenseName: nil,
            licenseURL: nil,
            isFavorite: true,
            localFileName: nil
        )

        XCTAssertThrowsError(try store.upsert(item)) { error in
            XCTAssertEqual(error as? JarvisJSONFileError, .unreadable)
        }
        XCTAssertThrowsError(try store.delete(item)) { error in
            XCTAssertEqual(error as? JarvisJSONFileError, .unreadable)
        }

        // 原文件原样留着，现场没丢。
        XCTAssertEqual(try Data(contentsOf: metadataURL), corruptPayload)
    }

    /// 写盘失败必须让视图模型知道：`toggleFavorite` 只靠 catch 决定要不要提示
    /// 「收藏失败」，静默报告成功会让星星闪一下又弹回去。
    ///
    /// #43：以前靠 `chmod 0o500` 造只读目录，root 跑测试时照样写得进去，
    /// 测试会误失败。注意报告里点的 `MoveFailingFileManager` 也帮不上忙——它只
    /// override 了 `moveItem`（管的是损坏文件的留证挪动），而写盘走的是
    /// `JarvisProtectedStorage.write`（`Data.write` atomic + `FileManager.default`），
    /// 根本不经过注入的 fileManager。这里改成把目录整个换成普通文件：
    /// 父路径不是目录时写盘在任何用户下都必定失败，与权限/身份无关。
    func testWallpaperStoreReportsFailedSaves() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-wallpaper-readonly-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let store = WallpaperStore(directoryURL: directory)
        let remoteURL = try XCTUnwrap(URL(string: "https://w.wallhaven.cc/readonly.jpg"))
        func makeItem(id: String) -> WallpaperItem {
            WallpaperItem(
                id: id,
                source: .wallhaven,
                sourceID: id,
                title: id,
                previewURL: remoteURL,
                originalURL: remoteURL,
                sourcePageURL: nil,
                authorName: nil,
                authorURL: nil,
                width: 2560,
                height: 1440,
                fileExtension: "jpg",
                licenseName: nil,
                licenseURL: nil,
                isFavorite: true,
                localFileName: nil
            )
        }

        // 先留下一条能读出来的元数据，再把目录换成普通文件让写盘必败。
        try store.upsert(makeItem(id: "wallhaven:first"))
        try FileManager.default.removeItem(at: directory)
        XCTAssertTrue(FileManager.default.createFile(atPath: directory.path, contents: nil))

        XCTAssertThrowsError(try store.upsert(makeItem(id: "wallhaven:second")), "写入失败没有报告")
        XCTAssertThrowsError(try store.delete(makeItem(id: "wallhaven:first")), "删除失败没有报告")
    }

    func testWallpaperStoreWritesMetadataWithOwnerOnlyPermissions() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-wallpaper-permission-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = WallpaperStore(directoryURL: directory)
        let remoteURL = try XCTUnwrap(URL(string: "https://w.wallhaven.cc/permission-test.jpg"))
        try store.upsert(WallpaperItem(
            id: "wallhaven:permission-test",
            source: .wallhaven,
            sourceID: "permission-test",
            title: "Permission test",
            previewURL: remoteURL,
            originalURL: remoteURL,
            sourcePageURL: nil,
            authorName: nil,
            authorURL: nil,
            width: 2560,
            height: 1440,
            fileExtension: "jpg",
            licenseName: nil,
            licenseURL: nil,
            isFavorite: true,
            localFileName: nil
        ))

        let metadataURL = directory.appendingPathComponent("metadata.json")
        let attributes = try FileManager.default.attributesOfItem(atPath: metadataURL.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testWallpaperStoreDeletesDownloadedFileAndMetadata() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-wallpaper-delete-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = WallpaperStore(directoryURL: directory)
        let sourceURL = directory.appendingPathComponent("source.png")
        try makeTestPNG().write(to: sourceURL)
        let item = WallpaperItem(
            id: "wallhaven:delete-test",
            source: .wallhaven,
            sourceID: "delete-test",
            title: "Delete test",
            previewURL: sourceURL,
            originalURL: sourceURL,
            sourcePageURL: nil,
            authorName: nil,
            authorURL: nil,
            width: 4,
            height: 2,
            fileExtension: "png",
            licenseName: nil,
            licenseURL: nil,
            isFavorite: false,
            localFileName: nil
        )

        let savedItem = try store.save(downloadedFileURL: sourceURL, for: item)
        let storedURL = try XCTUnwrap(store.localURL(for: savedItem))
        try store.delete(savedItem)

        XCTAssertFalse(FileManager.default.fileExists(atPath: storedURL.path))
        XCTAssertNil(store.localURL(for: savedItem))
        XCTAssertTrue(store.load().isEmpty)
    }

    @MainActor
    func testDesktopWallpaperServiceRejectsLockScreenTargetsBeforeTouchingScreens() {
        let service = DesktopWallpaperService(
            screensProvider: { [] }
        )

        XCTAssertThrowsError(
            try service.apply(
                imageURL: URL(fileURLWithPath: "/tmp/wallpaper.png"),
                target: .both
            )
        ) { error in
            XCTAssertEqual(error as? DesktopWallpaperServiceError, .lockScreenUnavailable)
        }
    }
}
