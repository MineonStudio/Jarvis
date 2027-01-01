import AppKit

extension AppModel {
    // MARK: - Clipboard workflow

    func configureClipboardRecording() {
        guard automaticClipboardRecordingEnabled else {
            clipboardService.stop()
            return
        }
        clipboardService.start(
            onChange: { [weak self] item in
                Task { @MainActor [weak self] in
                    self?.receiveClipboardItem(item)
                }
            },
            prepareCacheSpace: { [weak self, cacheStore = clipboardCacheStore, historyStore = screenshotHistoryStore, latestStore = screenshotCacheStore] bytes in
                let clipboard = cacheStore.usage()
                let screenshots = historyStore.storedUsage()
                let allowed = SharedCacheAdmission.allows(
                    usedBytes: clipboard.usedBytes + screenshots.bytes + latestStore.storedBytes(),
                    capacityBytes: clipboard.capacityBytes,
                    incomingBytes: bytes
                )
                if !allowed {
                    Task { @MainActor [weak self] in
                        self?.notifySharedCacheFull()
                    }
                }
                return allowed
            }
        )
    }

    func updateAutomaticClipboardRecordingEnabled(_ enabled: Bool) {
        automaticClipboardRecordingEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: clipboardRecordingEnabledKey)
        configureClipboardRecording()
        JarvisLog.info(
            category: .clipboard,
            event: "recording.preferenceChanged",
            fields: ["enabled": String(enabled)]
        )
        showToast(enabled ? "已开启自动记录剪贴板" : "已暂停自动记录剪贴板")
    }

    func updateHideSensitiveClipboardContent(_ hidden: Bool) {
        hideSensitiveClipboardContent = hidden
        UserDefaults.standard.set(hidden, forKey: hideSensitiveClipboardContentKey)
        showToast(hidden ? "敏感内容将默认隐藏" : "敏感内容将直接显示")
    }

    /// 剪贴板文本缓存迁移：把历史里内联存文本的老条目写成 textPath 文件。
    ///
    /// 迁移前只统计一次用量，文件写入放在后台队列。
    /// 写失败的条目打标持久化，下次启动跳过（内联文本仍在，条目照常可用）。
    func migrateClipboardTextCache() {
        struct Candidate: Sendable {
            let index: Int
            let id: UUID
            let text: String
        }
        let failedIDs = Self.textMigrationFailedIDs()
        let candidates: [Candidate] = clipboardItems.indices.compactMap { index in
            let item = clipboardItems[index]
            guard item.kind == .text,
                  item.textPath == nil,
                  !failedIDs.contains(item.id.uuidString),
                  let text = item.text,
                  !text.isEmpty
            else { return nil }
            return Candidate(index: index, id: item.id, text: text)
        }
        guard !candidates.isEmpty else { return }

        let cacheStore = clipboardCacheStore
        let historyStore = screenshotHistoryStore
        let latestStore = screenshotCacheStore

        Task.detached(priority: .utility) {
            let clipboardUsage = cacheStore.usage()
            var usedBytes = clipboardUsage.usedBytes + historyStore.storedUsage().bytes
                + latestStore.storedBytes()
            var succeeded: [(index: Int, id: UUID, path: String, snippet: String)] = []
            var failed: [UUID] = []
            for candidate in candidates {
                let data = Data(candidate.text.utf8)
                let incoming = Int64(data.count)
                guard SharedCacheAdmission.allows(
                    usedBytes: usedBytes,
                    capacityBytes: clipboardUsage.capacityBytes,
                    incomingBytes: incoming
                ) else {
                    break // 容量满了，后面的也不用试；不打标，下次启动容量可能已释放
                }
                if let path = cacheStore.storeData(data, fileExtension: "txt") {
                    usedBytes += incoming
                    succeeded.append((
                        candidate.index,
                        candidate.id,
                        path,
                        String(candidate.text.prefix(ClipboardItem.textSnippetPrefixLength))
                    ))
                } else {
                    failed.append(candidate.id)
                }
            }
            await MainActor.run { [weak self] in
                self?.applyTextMigration(succeeded, failed: failed)
            }
        }
    }

    private func applyTextMigration(
        _ succeeded: [(index: Int, id: UUID, path: String, snippet: String)],
        failed: [UUID]
    ) {
        for (index, id, path, snippet) in succeeded {
            // 后台写文件期间可能有新条目插入，下标可能漂移，用 id 二次确认。
            let target: Int? = if clipboardItems.indices.contains(index), clipboardItems[index].id == id {
                index
            } else {
                clipboardItems.firstIndex(where: { $0.id == id })
            }
            if let target {
                clipboardItems[target].textPath = path
                clipboardItems[target].isStoredCopy = true
                // 改进 #6：落盘成功就清空内联 text，避免密码等敏感内容在
                // JSON 索引和 txt 文件里各存一份；预览/搜索靠片段延续
                // （M-H 的约定），读/复制走 resolvedText。
                if clipboardItems[target].textSnippet == nil {
                    clipboardItems[target].textSnippet = snippet
                }
                clipboardItems[target].text = nil
            }
        }
        for id in failed {
            Self.markTextMigrationFailed(id: id)
        }
        guard !succeeded.isEmpty else { return }
        refreshClipboardCacheUsage()
        JarvisLog.info(
            category: .clipboard,
            event: "cache.textMigration.complete",
            fields: ["itemCount": String(succeeded.count)]
        )
        if !persistClipboardHistory() {
            JarvisLog.error(
                category: .clipboard,
                event: "history.textMigrationSave.failed",
                fields: ["recordCount": String(clipboardItems.count)]
            )
        }
    }

    private static let textMigrationFailedIDsKey = "clipboard.textMigration.failedIDs"

    private static func textMigrationFailedIDs() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: textMigrationFailedIDsKey) ?? [])
    }

    private static func markTextMigrationFailed(id: UUID) {
        var ids = textMigrationFailedIDs()
        ids.insert(id.uuidString)
        UserDefaults.standard.set(Array(ids), forKey: textMigrationFailedIDsKey)
    }

    func receiveClipboardItem(_ item: ClipboardItem) {
        let matchingItems = clipboardItems.filter { $0.fingerprint == item.fingerprint }
        let wasPinned = matchingItems.contains(where: \.isPinned)
        var item = item
        item.isPinned = wasPinned
        JarvisLog.notice(
            category: .clipboard,
            event: "history.itemReceived",
            fields: [
                "kind": item.kind.rawValue,
                "bytes": String(item.fileSize ?? 0),
                "storedCopy": String(item.isStoredCopy),
                "duplicateCount": String(matchingItems.count),
                "pinned": String(wasPinned)
            ]
        )

        if item.kind != .text,
           !item.hasLocalContent
        {
            JarvisLog.notice(
                category: .clipboard,
                event: "history.itemRejected",
                result: "unusableDuplicate",
                fields: ["kind": item.kind.rawValue]
            )
            return
        }

        clipboardItems.removeAll { $0.fingerprint == item.fingerprint }
        clipboardItems.append(item)
        clipboardItems = ClipboardOrdering.newestFirst(clipboardItems)
        scheduleClipboardHistorySave()

        let preservedPaths = Set(item.cachePaths)
        let stalePaths = matchingItems.flatMap(\.cachePaths).filter { !preservedPaths.contains($0) }
        clipboardCacheStore.removeLegacyFiles(
            atPaths: stalePaths,
            reason: "historyDuplicateReplacement"
        )
        JarvisLog.info(
            category: .clipboard,
            event: "history.itemApplied",
            result: "success",
            fields: [
                "recordCount": String(clipboardItems.count),
                "stalePathCount": String(stalePaths.count)
            ]
        )
        enqueueReceivedClipboardImage(item)
        refreshClipboardCacheUsage()
    }

    @discardableResult
    func persistClipboardHistory() -> Bool {
        clipboardSaveTask?.cancel()
        clipboardSaveTask = nil
        clipboardHistoryRevision += 1
        defer { pruneUnreferencedImageText() }
        return clipboardStore.save(clipboardItems, revision: clipboardHistoryRevision)
    }

    private func scheduleClipboardHistorySave() {
        clipboardSaveTask?.cancel()
        clipboardSaveTask = Task { @MainActor [weak self, clipboardHistoryWriter] in
            do {
                try await Task.sleep(nanoseconds: 150_000_000)
            } catch {
                return
            }

            guard !Task.isCancelled, let self else { return }
            self.clipboardSaveTask = nil

            // 取当前状态而不是调度时的快照：用户可能已经收藏或删除过条目。
            self.clipboardHistoryRevision += 1
            let revision = self.clipboardHistoryRevision
            guard await clipboardHistoryWriter.save(self.clipboardItems, revision: revision) else {
                self.showToast(JarvisFeedbackCopy.saveFailed)
                return
            }
        }
    }

    func copyClipboard(_ item: ClipboardItem) {
        guard writeClipboardItem(item) else {
            JarvisLog.notice(
                category: .clipboard,
                event: "history.copy.failed",
                result: "contentUnavailable",
                fields: ["kind": item.kind.rawValue]
            )
            showToast(JarvisFeedbackCopy.contentUnavailable)
            return
        }
        JarvisLog.info(
            category: .clipboard,
            event: "history.copy.complete",
            result: "success",
            fields: ["kind": item.kind.rawValue]
        )
        clipboardService.markCurrentPasteboardAsHandled()
        showToast(JarvisFeedbackCopy.copied)
    }

    func showClipboardMediaPreview(_ item: ClipboardItem) {
        guard item.canFullscreenPreview else {
            JarvisLog.notice(
                category: .clipboard,
                event: "preview.open.failed",
                result: "contentUnavailable",
                fields: ["kind": item.kind.rawValue]
            )
            if item.kind == .file {
                copyClipboard(item)
                return
            }
            showToast(item.kind == .text ? JarvisFeedbackCopy.textUnavailable : JarvisFeedbackCopy.mediaUnavailable)
            return
        }
        clipboardMediaPreviewController.show(item: item)
    }

    func showClipboardPanel() {
        toolUsage.recordOpen(.clipboard)
        clipboardPanelController.show(app: self)
    }

    func toggleClipboardPin(_ item: ClipboardItem) {
        guard let index = clipboardItems.firstIndex(where: { $0.id == item.id }) else { return }
        clipboardItems[index].isPinned.toggle()
        JarvisLog.info(
            category: .clipboard,
            event: "history.pinChanged",
            fields: [
                "kind": item.kind.rawValue,
                "pinned": String(clipboardItems[index].isPinned)
            ]
        )
        guard persistClipboardHistory() else {
            showToast(JarvisFeedbackCopy.saveFailed)
            return
        }
        showToast(clipboardItems.first(where: { $0.id == item.id })?.isPinned == true
            ? JarvisFeedbackCopy.favorited
            : JarvisFeedbackCopy.unfavorited)
    }

    @discardableResult
    func writeClipboardItem(_ item: ClipboardItem) -> Bool {
        let pasteboard = NSPasteboard.general

        switch item.kind {
        case .text:
            guard let text = item.resolvedText else { return false }
            pasteboard.clearContents()
            return pasteboard.setString(text, forType: .string)
        case .image:
            guard let path = item.imagePath,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let image = NSImage(data: data) else { return false }
            pasteboard.clearContents()
            let pasteboardItem = NSPasteboardItem()
            pasteboardItem.setData(data, forType: .png)
            if let tiffData = image.tiffRepresentation {
                pasteboardItem.setData(tiffData, forType: .tiff)
            }
            return pasteboard.writeObjects([pasteboardItem])
        case .file, .video:
            guard let path = item.filePath,
                  FileManager.default.fileExists(atPath: path) else { return false }
            pasteboard.clearContents()
            return pasteboard.writeObjects([URL(fileURLWithPath: path) as NSURL])
        }
    }

    func deleteClipboardItem(_ item: ClipboardItem) {
        JarvisLog.notice(
            category: .clipboard,
            event: "history.delete.begin",
            fields: ["kind": item.kind.rawValue]
        )
        _ = clipboardCacheStore.removeManagedFiles(for: [item], reason: "userDelete")
        clipboardItems.removeAll { $0.id == item.id }
        if !persistClipboardHistory() {
            showToast(JarvisFeedbackCopy.saveFailed)
            return
        }
        refreshClipboardCacheUsage()
        JarvisLog.info(
            category: .clipboard,
            event: "history.delete.complete",
            result: "success",
            fields: ["recordCount": String(clipboardItems.count)]
        )
        showToast(JarvisFeedbackCopy.deleted)
    }
}
