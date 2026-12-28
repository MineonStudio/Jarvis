import Foundation

struct JarvisStartupSnapshot: Sendable {
    let clipboardItems: [ClipboardItem]
    let screenshotHistory: [ScreenshotHistoryItem]
    let hasCachedScreenshot: Bool
    let screenshotForMigration: Data?
    let clipboardCacheAudit: ClipboardCacheAudit
    let clipboardCacheUsage: ClipboardCacheUsage
}

actor JarvisStartupRepository {
    func load() -> JarvisStartupSnapshot {
        let clipboardStore = ClipboardStore()
        let screenshotCacheStore = ScreenshotCacheStore()
        let screenshotHistoryStore = ScreenshotHistoryStore()
        let clipboardCacheStore = ClipboardCacheStore()

        let clipboardItems = clipboardStore.load()
        let screenshotHistory = screenshotHistoryStore.load()
        let audit = clipboardCacheStore.audit(items: clipboardItems)
        let screenshots = screenshotHistoryStore.storedUsage()
        let latestBytes = screenshotCacheStore.storedBytes()
        return JarvisStartupSnapshot(
            clipboardItems: clipboardItems,
            screenshotHistory: screenshotHistory,
            hasCachedScreenshot: latestBytes > 0,
            screenshotForMigration: screenshotHistory.isEmpty && latestBytes > 0 ? screenshotCacheStore.load() : nil,
            clipboardCacheAudit: audit,
            clipboardCacheUsage: ClipboardCacheUsage(
                usedBytes: audit.cacheBytes + screenshots.bytes + latestBytes,
                capacityBytes: audit.capacityBytes,
                fileCount: audit.cacheFileCount + screenshots.fileCount + (latestBytes > 0 ? 1 : 0),
                clipboardBytes: audit.cacheBytes,
                screenshotBytes: screenshots.bytes + latestBytes
            )
        )
    }
}

/// 剪贴板历史的后台写入者。与 AppModel 共用同一个 `ClipboardStore`，
/// 让版本号与文件锁只有一份，两个写入者才真正互斥。
actor ClipboardHistoryWriter {
    private let store: ClipboardStore

    init(store: ClipboardStore) {
        self.store = store
    }

    func save(_ items: [ClipboardItem], revision: UInt64) -> Bool {
        store.save(items, revision: revision)
    }
}
