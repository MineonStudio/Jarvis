import Foundation

final class ClipboardCacheStore: @unchecked Sendable {
    static let defaultMaximumBytes: Int64 = 5 * 1024 * 1024 * 1024
    static let minimumMaximumBytes: Int64 = 256 * 1024 * 1024
    static let maximumMaximumBytes: Int64 = 10 * 1024 * 1024 * 1024
    static let supportedMaximumBytes: [Int64] = [minimumMaximumBytes]
        + (1 ... 10).map { Int64($0) * 1024 * 1024 * 1024 }

    private static let directoryKey = "jarvis.clipboard.cache.directory"
    private static let maximumBytesKey = "jarvis.clipboard.cache.maximum-bytes"

    let fileManager: FileManager
    private let defaults: UserDefaults
    private let lock = NSLock()
    private var directoryURL: URL
    private var maximumBytes: Int64

    init(
        fileManager: FileManager = .default,
        defaults: UserDefaults = .standard
    ) {
        self.fileManager = fileManager
        self.defaults = defaults

        let defaultDirectory = Self.defaultDirectory(fileManager: fileManager)
        let storedDirectory = defaults.string(forKey: Self.directoryKey)
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
        directoryURL = storedDirectory ?? defaultDirectory

        let storedMaximum = defaults.object(forKey: Self.maximumBytesKey) as? NSNumber
        maximumBytes = Self.normalizedMaximumBytes(storedMaximum?.int64Value ?? Self.defaultMaximumBytes)

        JarvisProtectedStorage.prepareDirectory(directoryURL, fileManager: fileManager)
        JarvisLog.info(
            category: .clipboard,
            event: "cache.initialized",
            fields: [
                "directory": JarvisLogRedactor.path(directoryURL.path),
                "configuredDirectory": String(storedDirectory != nil),
                "capacityBytes": String(maximumBytes)
            ]
        )
    }

    func withLockedDirectory<T>(_ body: (URL) -> T) -> T {
        lock.withLock { body(directoryURL) }
    }

    var currentDirectoryURL: URL {
        lock.withLock { directoryURL }
    }

    var currentMaximumBytes: Int64 {
        lock.withLock { maximumBytes }
    }

    func updateMaximumBytes(_ value: Int64) {
        let clamped = Self.normalizedMaximumBytes(value)
        lock.withLock {
            maximumBytes = clamped
            defaults.set(clamped, forKey: Self.maximumBytesKey)
        }
        JarvisLog.info(
            category: .clipboard,
            event: "cache.capacityChanged",
            fields: ["capacityBytes": String(clamped)]
        )
    }

    func usage() -> ClipboardCacheUsage {
        lock.withLock { usageLocked() }
    }

    func audit(items: [ClipboardItem]) -> ClipboardCacheAudit {
        lock.withLock {
            var referenceCount = 0
            var missingReferenceCount = 0
            var missingByKind = Dictionary(
                uniqueKeysWithValues: ClipboardKind.allCases.map { ($0.rawValue, 0) }
            )
            var missingByReferenceType = [
                "textPath": 0,
                "imagePath": 0,
                "filePath": 0,
                "thumbnailPath": 0
            ]
            var unusableRecordCount = 0

            for item in items {
                func check(_ path: String?, as type: String) -> Bool {
                    guard let path else { return false }
                    referenceCount += 1
                    if fileManager.fileExists(atPath: path) {
                        return true
                    }
                    missingReferenceCount += 1
                    missingByKind[item.kind.rawValue, default: 0] += 1
                    missingByReferenceType[type, default: 0] += 1
                    return false
                }
                let hasText = check(item.textPath, as: "textPath")
                let hasImage = check(item.imagePath, as: "imagePath")
                let hasFile = check(item.filePath, as: "filePath")
                _ = check(item.thumbnailPath, as: "thumbnailPath")

                let isUsable = switch item.kind {
                case .text:
                    item.text != nil || hasText
                case .image:
                    hasImage
                case .file, .video:
                    hasFile
                }
                if !isUsable {
                    unusableRecordCount += 1
                }
            }

            let usage = usageLocked()
            return ClipboardCacheAudit(
                historyCount: items.count,
                referenceCount: referenceCount,
                missingReferenceCount: missingReferenceCount,
                missingByKind: missingByKind,
                missingByReferenceType: missingByReferenceType,
                unusableRecordCount: unusableRecordCount,
                cacheFileCount: usage.fileCount,
                cacheBytes: usage.usedBytes,
                capacityBytes: usage.capacityBytes
            )
        }
    }
}

extension ClipboardCacheStore {
    func storeFile(_ sourceURL: URL, fileSize: Int64) -> String? {
        let operationID = JarvisLog.operationID()
        let startedAt = Date()
        JarvisLog.debug(
            category: .clipboard,
            event: "cache.write.begin",
            operationID: operationID,
            fields: [
                "kind": "file",
                "requestedBytes": String(fileSize),
                "extension": sourceURL.pathExtension.lowercased()
            ]
        )
        let destination: URL? = lock.withLock {
            guard
                let values = try? sourceURL.resourceValues(
                    forKeys: [.isRegularFileKey, .fileSizeKey]
                ),
                values.isRegularFile == true,
                let sourceSize = values.fileSize,
                sourceSize >= 0,
                Int64(sourceSize) <= maximumBytes,
                usageLocked().usedBytes + Int64(sourceSize) <= maximumBytes
            else {
                return nil
            }
            return makeDestinationLocked(extension: sourceURL.pathExtension)
        }
        guard let destination else {
            JarvisLog.notice(
                category: .clipboard,
                event: "cache.write.rejected",
                operationID: operationID,
                result: "capacityOrSourceRejected",
                fields: [
                    "kind": "file",
                    "requestedBytes": String(fileSize)
                ]
            )
            return nil
        }

        do {
            try fileManager.copyItem(at: sourceURL, to: destination)
            do {
                try fileManager.setAttributes(
                    [.posixPermissions: 0o600],
                    ofItemAtPath: destination.path
                )
            } catch {
                // #17：chmod 失败不能吞——权限失败意味着敏感缓存可能以默认
                // umask 落盘。直接 throw，外层 catch 会删文件、记 error 日志、
                // 视同写入失败返回 nil。
                throw error
            }
            JarvisLog.info(
                category: .clipboard,
                event: "cache.write.complete",
                operationID: operationID,
                durationMilliseconds: Date().timeIntervalSince(startedAt) * 1000,
                result: "success",
                fields: [
                    "kind": "file",
                    "bytes": String(fileSize),
                    "destination": JarvisLogRedactor.path(destination.path)
                ]
            )
            return destination.path
        } catch {
            try? fileManager.removeItem(at: destination)
            JarvisLog.error(
                category: .clipboard,
                event: "cache.write.failed",
                error: error,
                operationID: operationID,
                durationMilliseconds: Date().timeIntervalSince(startedAt) * 1000,
                fields: ["kind": "file"]
            )
            return nil
        }
    }

    func storeData(_ data: Data, fileExtension: String) -> String? {
        let operationID = JarvisLog.operationID()
        let startedAt = Date()
        JarvisLog.debug(
            category: .clipboard,
            event: "cache.write.begin",
            operationID: operationID,
            fields: [
                "kind": fileExtension.lowercased() == "txt" ? "text" : "image",
                "requestedBytes": String(data.count),
                "extension": fileExtension.lowercased()
            ]
        )
        let destination: URL? = lock.withLock {
            let dataSize = Int64(data.count)
            guard
                dataSize <= maximumBytes,
                usageLocked().usedBytes + dataSize <= maximumBytes
            else {
                return nil
            }
            return makeDestinationLocked(extension: fileExtension)
        }
        guard let destination else {
            JarvisLog.notice(
                category: .clipboard,
                event: "cache.write.rejected",
                operationID: operationID,
                result: "capacityExceeded",
                fields: [
                    "kind": fileExtension.lowercased() == "txt" ? "text" : "image",
                    "requestedBytes": String(data.count)
                ]
            )
            return nil
        }

        do {
            try JarvisProtectedStorage.write(data, to: destination)
            JarvisLog.info(
                category: .clipboard,
                event: "cache.write.complete",
                operationID: operationID,
                durationMilliseconds: Date().timeIntervalSince(startedAt) * 1000,
                result: "success",
                fields: [
                    "kind": fileExtension.lowercased() == "txt" ? "text" : "image",
                    "bytes": String(data.count),
                    "destination": JarvisLogRedactor.path(destination.path)
                ]
            )
            return destination.path
        } catch {
            try? fileManager.removeItem(at: destination)
            JarvisLog.error(
                category: .clipboard,
                event: "cache.write.failed",
                error: error,
                operationID: operationID,
                durationMilliseconds: Date().timeIntervalSince(startedAt) * 1000,
                fields: [
                    "kind": fileExtension.lowercased() == "txt" ? "text" : "image",
                    "bytes": String(data.count)
                ]
            )
            return nil
        }
    }

    /// Both the supplied path and its resolved target must belong to the
    /// cache. This also rejects a cache subdirectory symlinked outside it.
    func isOwnedFileURL(_ url: URL, in directory: URL) -> Bool {
        let root = directory.standardizedFileURL
        let candidate = url.standardizedFileURL
        guard candidate.path.hasPrefix(root.path + "/"),
              candidate.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/")
        else { return false }
        return (try? candidate.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true
    }
}

extension ClipboardCacheStore {
    func migrateManagedFiles(
        for items: [ClipboardItem],
        to newDirectoryURL: URL
    ) throws -> ClipboardCacheMigration {
        let operationID = JarvisLog.operationID()
        let oldDirectory = currentDirectoryURL
        let destinationDirectory = newDirectoryURL.standardizedFileURL
        JarvisLog.notice(
            category: .clipboard,
            event: "cache.migration.begin",
            operationID: operationID,
            fields: [
                "sourceDirectory": JarvisLogRedactor.path(oldDirectory.path),
                "destinationDirectory": JarvisLogRedactor.path(destinationDirectory.path),
                "itemCount": String(items.count)
            ]
        )

        do {
            let migration = try lock.withLock {
                let oldDirectoryURL = directoryURL.standardizedFileURL
                let destinationDirectoryURL = newDirectoryURL.standardizedFileURL
                guard oldDirectoryURL != destinationDirectoryURL else {
                    return ClipboardCacheMigration(items: items, legacyPaths: [])
                }

                try fileManager.createDirectory(
                    at: destinationDirectoryURL,
                    withIntermediateDirectories: true
                )

                var migratedItems = items
                var copiedPaths: [String] = []
                var oldPaths: [String] = []

                do {
                    let paths: [WritableKeyPath<ClipboardItem, String?>] = [\.textPath, \.imagePath, \.filePath, \.thumbnailPath]
                    for index in migratedItems.indices {
                        for key in paths {
                            guard let original = migratedItems[index][keyPath: key],
                                  let copy = try copyManagedFile(original, from: oldDirectoryURL, to: destinationDirectoryURL)
                            else { continue }
                            migratedItems[index][keyPath: key] = copy
                            copiedPaths.append(copy)
                            oldPaths.append(original)
                        }
                    }

                    directoryURL = destinationDirectoryURL
                    defaults.set(destinationDirectoryURL.path, forKey: Self.directoryKey)
                    return ClipboardCacheMigration(items: migratedItems, legacyPaths: oldPaths)
                } catch {
                    for copiedPath in copiedPaths {
                        try? fileManager.removeItem(atPath: copiedPath)
                    }
                    throw error
                }
            }
            JarvisLog.info(
                category: .clipboard,
                event: "cache.migration.complete",
                operationID: operationID,
                result: "success",
                fields: [
                    "itemCount": String(migration.items.count),
                    "legacyPathCount": String(migration.legacyPaths.count)
                ]
            )
            return migration
        } catch {
            JarvisLog.error(
                category: .clipboard,
                event: "cache.migration.failed",
                error: error,
                operationID: operationID,
                fields: ["itemCount": String(items.count)]
            )
            throw error
        }
    }

    private func copyManagedFile(
        _ path: String,
        from oldDirectoryURL: URL,
        to destinationDirectoryURL: URL
    ) throws -> String? {
        let sourceURL = URL(fileURLWithPath: path).standardizedFileURL
        guard
            isOwnedFileURL(sourceURL, in: oldDirectoryURL),
            fileManager.fileExists(atPath: sourceURL.path),
            (try? sourceURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        else {
            return nil
        }

        var destinationURL = destinationDirectoryURL.appendingPathComponent(
            sourceURL.lastPathComponent,
            isDirectory: false
        )
        if fileManager.fileExists(atPath: destinationURL.path) {
            destinationURL = destinationDirectoryURL.appendingPathComponent(
                "migrated-\(UUID().uuidString)-\(sourceURL.lastPathComponent)",
                isDirectory: false
            )
        }
        try fileManager.copyItem(at: sourceURL, to: destinationURL)
        return destinationURL.path
    }

    private func makeDestinationLocked(extension fileExtension: String) -> URL? {
        do {
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let suffix = fileExtension.isEmpty ? "" : ".\(fileExtension)"
            return directoryURL.appendingPathComponent(
                "item-\(UUID().uuidString)\(suffix)",
                isDirectory: false
            )
        } catch {
            JarvisLog.error(
                category: .clipboard,
                event: "cache.directoryCreate.failed",
                error: error
            )
            return nil
        }
    }

    private func usageLocked() -> ClipboardCacheUsage {
        guard let enumerator = fileManager.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ClipboardCacheUsage(
                usedBytes: 0,
                capacityBytes: maximumBytes,
                fileCount: 0
            )
        }

        var usedBytes: Int64 = 0
        var fileCount = 0
        for case let url as URL in enumerator {
            guard
                let values = try? url.resourceValues(
                    forKeys: [.isRegularFileKey, .fileSizeKey]
                ),
                values.isRegularFile == true
            else {
                continue
            }
            usedBytes += Int64(values.fileSize ?? 0)
            fileCount += 1
        }
        return ClipboardCacheUsage(
            usedBytes: usedBytes,
            capacityBytes: maximumBytes,
            fileCount: fileCount
        )
    }

    private static func defaultDirectory(fileManager: FileManager) -> URL {
        let support = (try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fileManager.temporaryDirectory
        return support.appendingPathComponent(
            "\(JarvisAppIdentity.dataDirectoryName)/Clipboard",
            isDirectory: true
        )
    }

    static func normalizedMaximumBytes(_ value: Int64) -> Int64 {
        let clamped = min(max(value, minimumMaximumBytes), maximumMaximumBytes)
        return supportedMaximumBytes.min { lhs, rhs in
            abs(lhs - clamped) < abs(rhs - clamped)
        } ?? defaultMaximumBytes
    }
}

private extension NSLock {
    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
