import Foundation

extension ClipboardCacheStore {
    private func removeStoredFile(atPath path: String) {
        let operationID = JarvisLog.operationID()
        do {
            try fileManager.removeItem(atPath: path)
            JarvisLog.info(
                category: .clipboard,
                event: "cache.fileDelete.complete",
                operationID: operationID,
                result: "success",
                fields: ["path": JarvisLogRedactor.path(path)]
            )
        } catch CocoaError.fileNoSuchFile {
            JarvisLog.notice(
                category: .clipboard,
                event: "cache.fileDelete.complete",
                operationID: operationID,
                result: "alreadyMissing",
                fields: ["path": JarvisLogRedactor.path(path)]
            )
        } catch {
            JarvisLog.error(
                category: .clipboard,
                event: "cache.fileDelete.failed",
                error: error,
                operationID: operationID,
                fields: ["path": JarvisLogRedactor.path(path)]
            )
        }
    }

    func removeLegacyFiles(
        atPaths paths: [String],
        ownedBy previousDirectory: URL? = nil,
        reason: String = "legacyCleanup"
    ) {
        guard !paths.isEmpty else { return }
        let root = previousDirectory ?? currentDirectoryURL
        let ownedPaths = paths.filter {
            isOwnedFileURL(URL(fileURLWithPath: $0), in: root)
        }
        JarvisLog.debug(
            category: .clipboard,
            event: "cache.legacyDelete.begin",
            fields: [
                "pathCount": String(paths.count),
                "reason": reason
            ]
        )
        for path in ownedPaths {
            removeStoredFile(atPath: path)
        }
        JarvisLog.info(
            category: .clipboard,
            event: "cache.legacyDelete.complete",
            result: "success",
            fields: [
                "pathCount": String(ownedPaths.count),
                "skippedPathCount": String(paths.count - ownedPaths.count),
                "reason": reason
            ]
        )
    }

    /// Removes only files owned by the configured cache directory.
    /// External source files referenced by clipboard history are never touched.
    @discardableResult
    func removeManagedFiles(for items: [ClipboardItem], reason: String = "manual") -> Bool {
        removeManagedFilesReportingBytes(for: items, reason: reason).succeeded
    }

    /// 同 `removeManagedFiles`，另外回报释放了多少字节。
    ///
    /// 淘汰缓存时删一条就要更新一次用量，而 `usage()` 会递归枚举整个缓存目录——
    /// 淘汰 30 条就是 31 次全目录扫描，全在主线程上。删除时本来就要 stat 每个文件，
    /// 顺手量一下大小，调用方做减法就够了。
    func removeManagedFilesReportingBytes(
        for items: [ClipboardItem],
        reason: String = "manual"
    ) -> (succeeded: Bool, freedBytes: Int64, removedFileCount: Int) {
        let operationID = JarvisLog.operationID()
        let result = withLockedDirectory { directoryURL in
            var succeeded = true
            var removedFileCount = 0
            var freedBytes: Int64 = 0
            for item in items {
                for url in managedFileURLs(for: item, in: directoryURL) {
                    guard fileManager.fileExists(atPath: url.path) else { continue }
                    let size = (try? fileManager.attributesOfItem(atPath: url.path)[.size])
                        .flatMap { $0 as? NSNumber }?.int64Value ?? 0
                    do {
                        try fileManager.removeItem(at: url)
                        removedFileCount += 1
                        freedBytes += size
                    } catch {
                        succeeded = false
                        JarvisLog.error(
                            category: .clipboard,
                            event: "cache.delete.failed",
                            error: error,
                            operationID: operationID,
                            fields: [
                                "reason": reason,
                                "kind": item.kind.rawValue
                            ]
                        )
                    }
                }
            }
            return (
                succeeded
                    && items.allSatisfy { managedFileURLs(for: $0, in: directoryURL).allSatisfy { !fileManager.fileExists(atPath: $0.path) } },
                freedBytes,
                removedFileCount
            )
        }
        JarvisLog.info(
            category: .clipboard,
            event: "cache.delete.complete",
            operationID: operationID,
            result: result.0 ? "success" : "partialFailure",
            fields: [
                "reason": reason,
                "itemCount": String(items.count),
                "fileCount": String(result.2),
                "bytes": String(result.1)
            ]
        )
        return (result.0, result.1, result.2)
    }

    /// #19 说明：生产代码暂无调用方，但 ClipboardTests 有 4 个用例钉住其行为，
    /// 故保留。与 `hasManagedReferences(for:)` 的区别：本函数要求文件真实存在；
    /// 后者只要求路径仍在缓存目录名下（文件被外部清掉也算 true，供清理逻辑用）。
    /// 选型时别混用。
    func hasManagedFiles(for item: ClipboardItem) -> Bool {
        withLockedDirectory { directoryURL in
            managedFileURLs(for: item, in: directoryURL).contains { fileManager.fileExists(atPath: $0.path) }
        }
    }

    /// Returns whether the history item still points at a path owned by the
    /// configured cache directory, even when that file has already gone
    /// missing. Cleanup needs this distinction so stale history records can
    /// be removed after the cache directory was cleared externally.
    func hasManagedReferences(for item: ClipboardItem) -> Bool {
        withLockedDirectory { directoryURL in
            !managedFileURLs(for: item, in: directoryURL).isEmpty
        }
    }

    @discardableResult
    func removeOrphanedManagedFiles(
        referencedPaths: Set<String>,
        olderThan: Date? = nil,
        reason: String = "orphanCleanup"
    ) -> Bool {
        let operationID = JarvisLog.operationID()
        let removed: (Bool, Int) = withLockedDirectory { directoryURL in
            guard let enumerator = fileManager.enumerator(
                at: directoryURL,
                includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else {
                return (false, 0)
            }

            let referenced = Set(referencedPaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
            var didRemove = false
            var removedFileCount = 0
            for case let url as URL in enumerator {
                let standardizedURL = url.standardizedFileURL
                guard
                    Self.isManagedFilename(standardizedURL.lastPathComponent),
                    !referenced.contains(standardizedURL.path),
                    let values = try? standardizedURL.resourceValues(
                        forKeys: [.isRegularFileKey, .contentModificationDateKey]
                    ),
                    values.isRegularFile == true,
                    (olderThan.map { (values.contentModificationDate ?? .distantFuture) < $0 } ?? true)
                else {
                    continue
                }

                do {
                    try fileManager.removeItem(at: standardizedURL)
                    didRemove = true
                    removedFileCount += 1
                } catch {
                    JarvisLog.error(
                        category: .clipboard,
                        event: "cache.orphanDelete.failed",
                        error: error,
                        operationID: operationID,
                        fields: ["reason": reason]
                    )
                }
            }
            return (didRemove, removedFileCount)
        }
        JarvisLog.info(
            category: .clipboard,
            event: "cache.orphanDelete.complete",
            operationID: operationID,
            result: "success",
            fields: [
                "reason": reason,
                "fileCount": String(removed.1)
            ]
        )
        return removed.0
    }

    private func managedFileURLs(for item: ClipboardItem, in directoryURL: URL) -> [URL] {
        let paths = item.cachePaths
        return paths.compactMap { (path: String) -> URL? in
            let url = URL(fileURLWithPath: path).standardizedFileURL
            guard isOwnedFileURL(url, in: directoryURL) else { return nil }
            guard item.isStoredCopy || Self.isManagedFilename(url.lastPathComponent) else {
                return nil
            }
            return url
        }.reduce(into: [URL]()) { (result: inout [URL], url: URL) in
            if !result.contains(url) {
                result.append(url)
            }
        }
    }

    private static func isManagedFilename(_ filename: String) -> Bool {
        filename.hasPrefix("item-") || filename.hasPrefix("migrated-")
    }
}
