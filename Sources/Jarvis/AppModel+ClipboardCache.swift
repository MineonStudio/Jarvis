import AppKit

extension AppModel {
    func refreshClipboardCacheUsage() {
        let cacheStore = clipboardCacheStore
        let historyStore = screenshotHistoryStore
        let latestScreenshotStore = screenshotCacheStore
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let clipboard = cacheStore.usage()
            let screenshots = historyStore.storedUsage()
            let latestBytes = latestScreenshotStore.storedBytes()
            let usage = ClipboardCacheUsage(
                usedBytes: clipboard.usedBytes + screenshots.bytes + latestBytes,
                capacityBytes: clipboard.capacityBytes,
                fileCount: clipboard.fileCount + screenshots.fileCount + (latestBytes > 0 ? 1 : 0),
                clipboardBytes: clipboard.usedBytes,
                screenshotBytes: screenshots.bytes + latestBytes
            )
            DispatchQueue.main.async {
                self?.clipboardCacheUsage = usage
            }
        }
    }

    func notifySharedCacheFull() {
        let now = Date()
        if let lastCacheFullNotice, now.timeIntervalSince(lastCacheFullNotice) < 3 {
            return
        }
        lastCacheFullNotice = now
        showToast(JarvisFeedbackCopy.cacheFull)
    }

    func updateClipboardCacheMaximumBytes(_ value: Int64) {
        let requestedMaximum = ClipboardCacheStore.normalizedMaximumBytes(value)
        let clipboard = clipboardCacheStore.usage()
        let screenshots = screenshotHistoryStore.storedUsage()
        let latestBytes = screenshotCacheStore.storedBytes()
        let usedBytes = clipboard.usedBytes + screenshots.bytes + latestBytes
        let usage = ClipboardCacheUsage(
            usedBytes: usedBytes,
            capacityBytes: clipboard.capacityBytes,
            fileCount: clipboard.fileCount + screenshots.fileCount + (latestBytes > 0 ? 1 : 0),
            clipboardBytes: clipboard.usedBytes,
            screenshotBytes: screenshots.bytes + latestBytes
        )
        guard requestedMaximum >= usedBytes else {
            JarvisLog.notice(
                category: .clipboard,
                event: "cache.capacityChange.rejected",
                result: "belowCurrentUsage",
                fields: [
                    "requestedBytes": String(requestedMaximum),
                    "usedBytes": String(usage.usedBytes)
                ]
            )
            showToast(JarvisFeedbackCopy.cacheMinimumTooLow(cacheSizeDescription(usage.usedBytes)))
            clipboardCacheUsage = usage
            return
        }

        clipboardCacheStore.updateMaximumBytes(requestedMaximum)
        clipboardCacheMaximumBytes = clipboardCacheStore.currentMaximumBytes
        refreshClipboardCacheUsage()
    }

    func updateClipboardCacheAutoCleanupPeriod(_ period: ClipboardCacheCleanupPeriod) {
        clipboardCacheAutoCleanupPeriod = period
        clipboardCacheAutoCleanupEnabled = period != .never
        UserDefaults.standard.set(period.rawValue, forKey: clipboardCacheAutoCleanupPeriodKey)
        UserDefaults.standard.set(clipboardCacheAutoCleanupEnabled, forKey: clipboardCacheAutoCleanupEnabledKey)
        JarvisLog.info(
            category: .clipboard,
            event: "cache.autoCleanupPeriod.changed",
            fields: ["period": period.rawValue]
        )
        configureClipboardCacheAutoCleanup()
    }

    @discardableResult
    func clearClipboardCache(
        category: ClipboardCacheCategory = .all,
        olderThan: Date? = nil,
        automatically: Bool = false
    ) -> Int {
        let reason = automatically ? "automatic.age" : "manual.category"
        JarvisLog.notice(
            category: .clipboard,
            event: "cache.cleanup.begin",
            fields: [
                "reason": reason,
                "category": category.rawValue,
                "hasCutoff": String(olderThan != nil)
            ]
        )
        guard category != .favorites else {
            if !automatically {
                showToast(JarvisFeedbackCopy.pinnedCacheManual)
            }
            return 0
        }

        let candidates = clipboardItems.filter { item in
            let matchesAge = olderThan.map { item.createdAt < $0 } ?? true
            return !item.isPinned
                && category.matches(item)
                && matchesAge
                && clipboardCacheStore.hasManagedReferences(for: item)
        }

        var removedIDs = Set<UUID>()
        var failedCount = 0
        for item in candidates {
            if clipboardCacheStore.removeManagedFiles(for: [item], reason: reason) {
                removedIDs.insert(item.id)
            } else {
                failedCount += 1
            }
        }
        clipboardItems.removeAll { removedIDs.contains($0.id) }

        let removedScreenshotCount = category == .all ? removeExpiredScreenshots(before: olderThan) : 0
        let removedOrphans = category == .all && clipboardCacheStore.removeOrphanedManagedFiles(
            referencedPaths: Set(clipboardItems.flatMap(\.cachePaths)),
            olderThan: olderThan,
            reason: reason
        )
        let didChange = !removedIDs.isEmpty || removedScreenshotCount > 0 || removedOrphans

        guard didChange else {
            if !automatically, failedCount > 0 {
                showToast(JarvisFeedbackCopy.cacheCleanupFailed(failedCount))
            } else if !automatically {
                showToast(JarvisFeedbackCopy.noMatchingCache)
            }
            JarvisLog.info(
                category: .clipboard,
                event: "cache.cleanup.complete",
                result: "noOp",
                fields: [
                    "reason": reason,
                    "candidateCount": String(candidates.count),
                    "failedCount": String(failedCount)
                ]
            )
            return 0
        }

        if !persistClipboardHistory() {
            showToast(JarvisFeedbackCopy.saveFailed)
        }
        refreshClipboardCacheUsage()
        if !automatically {
            let count = removedIDs.count + removedScreenshotCount
            showToast(failedCount > 0
                ? JarvisFeedbackCopy.cleanedCachePartial(removed: count, failed: failedCount)
                : JarvisFeedbackCopy.cleanedCache(count))
        }
        JarvisLog.info(
            category: .clipboard,
            event: "cache.cleanup.complete",
            result: failedCount == 0 ? "success" : "partialFailure",
            fields: [
                "reason": reason,
                "removedCount": String(removedIDs.count),
                "removedScreenshotCount": String(removedScreenshotCount),
                "failedCount": String(failedCount)
            ]
        )
        return removedIDs.count + removedScreenshotCount
    }

    private func removeExpiredScreenshots(before cutoff: Date?) -> Int {
        guard let cutoff else { return 0 }
        let count = screenshotHistoryStore.delete(olderThan: cutoff)
        if count > 0 {
            screenshotHistory = screenshotHistoryStore.load()
        }
        return count + (screenshotCacheStore.removeIfModified(before: cutoff) ? 1 : 0)
    }

    func chooseClipboardCacheDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择"
        panel.message = "请选择一个专用的空文件夹（建议新建一个）。不要选文稿、桌面等已有文件的目录：目录内所有文件都会被计入缓存占用。截图仍在应用目录，占用计入同一上限。"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let oldDirectoryURL = clipboardCacheStore.currentDirectoryURL
            let migration = try clipboardCacheStore.migrateManagedFiles(
                for: clipboardItems,
                to: url
            )
            clipboardItems = migration.items
            clipboardCacheDirectoryURL = clipboardCacheStore.currentDirectoryURL
            if !persistClipboardHistory() {
                if let rollback = try? clipboardCacheStore.migrateManagedFiles(
                    for: clipboardItems,
                    to: oldDirectoryURL
                ) {
                    clipboardItems = rollback.items
                    clipboardCacheStore.removeLegacyFiles(
                        atPaths: rollback.legacyPaths,
                        ownedBy: url,
                        reason: "cacheDirectoryMigrationRollback"
                    )
                    clipboardCacheDirectoryURL = clipboardCacheStore.currentDirectoryURL
                }
                showToast(JarvisFeedbackCopy.saveFailed)
            } else {
                clipboardCacheStore.removeLegacyFiles(
                    atPaths: migration.legacyPaths,
                    ownedBy: oldDirectoryURL,
                    reason: "cacheDirectoryMigrationComplete"
                )
                showToast(JarvisFeedbackCopy.cacheDirectoryUpdated)
            }
            refreshClipboardCacheUsage()
        } catch {
            JarvisLog.error(
                category: .clipboard,
                event: "cache.directoryChange.failed",
                error: error
            )
            showToast(JarvisFeedbackCopy.cacheDirectorySwitchFailed)
        }
    }

    private func cacheSizeDescription(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.includesUnit = true
        formatter.includesCount = true
        return formatter.string(fromByteCount: bytes)
    }

    func loadClipboardCacheCleanupSettings() {
        let defaults = UserDefaults.standard
        automaticClipboardRecordingEnabled = defaults.object(forKey: clipboardRecordingEnabledKey) as? Bool ?? true
        hideSensitiveClipboardContent = defaults.object(forKey: hideSensitiveClipboardContentKey) as? Bool ?? true
        let wasCleanupEnabled = defaults.bool(forKey: clipboardCacheAutoCleanupEnabledKey)
        if wasCleanupEnabled {
            let savedPeriod = defaults.string(forKey: clipboardCacheAutoCleanupPeriodKey)
                .flatMap(ClipboardCacheCleanupPeriod.init(rawValue:))
            clipboardCacheAutoCleanupPeriod = savedPeriod.flatMap { $0 == .never ? nil : $0 } ?? .sevenDays
        } else {
            clipboardCacheAutoCleanupPeriod = .never
        }
        clipboardCacheAutoCleanupEnabled = clipboardCacheAutoCleanupPeriod != .never
    }

    func configureClipboardCacheAutoCleanup() {
        clipboardCacheCleanupTimer?.invalidate()
        clipboardCacheCleanupTimer = nil
        guard clipboardCacheAutoCleanupEnabled,
              let cutoffDate = clipboardCacheAutoCleanupPeriod.cutoffDate
        else {
            JarvisLog.debug(
                category: .clipboard,
                event: "cache.autoCleanup.disabled"
            )
            return
        }

        JarvisLog.info(
            category: .clipboard,
            event: "cache.autoCleanup.started",
            fields: ["period": clipboardCacheAutoCleanupPeriod.rawValue]
        )
        clearClipboardCache(olderThan: cutoffDate, automatically: true)
        clipboardCacheCleanupTimer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      let cutoffDate = self.clipboardCacheAutoCleanupPeriod.cutoffDate
                else { return }
                self.clearClipboardCache(
                    olderThan: cutoffDate,
                    automatically: true
                )
            }
        }
    }
}
