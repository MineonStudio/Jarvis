import AppKit
import Foundation
import ImageIO

enum WallpaperImageValidation {
    static func dimensions(for fileURL: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              width.intValue > 0,
              height.intValue > 0
        else {
            return nil
        }
        return CGSize(width: width.intValue, height: height.intValue)
    }

    static func isValidImage(at fileURL: URL) -> Bool {
        dimensions(for: fileURL) != nil
    }
}

final class WallpaperStore {
    private let fileManager: FileManager
    let directoryURL: URL
    private let file: JarvisJSONFile<[WallpaperItem]>

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let directory = JarvisAppDirectory.url("Wallpapers", fileManager: fileManager)
        directoryURL = directory
        file = JarvisJSONFile(
            directoryURL: directory,
            fileName: "metadata.json",
            logDomain: "wallpaper.metadata",
            fileManager: fileManager
        )
    }

    init(directoryURL: URL, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.directoryURL = directoryURL
        file = JarvisJSONFile(
            directoryURL: directoryURL,
            fileName: "metadata.json",
            logDomain: "wallpaper.metadata",
            fileManager: fileManager
        )
    }

    func load() -> [WallpaperItem] {
        storedItems().filter { localURL(for: $0) != nil }
    }

    func loadFavorites() -> [WallpaperItem] {
        storedItems().filter(\.isFavorite)
    }

    private func storedItems() -> [WallpaperItem] {
        file.readOrDefault([])
    }

    func localURL(for item: WallpaperItem) -> URL? {
        guard let fileName = item.localFileName,
              isSafeFileName(fileName)
        else {
            return nil
        }
        let url = directoryURL.appendingPathComponent(fileName, isDirectory: false)
        guard url.deletingLastPathComponent().standardizedFileURL == directoryURL.standardizedFileURL,
              fileManager.fileExists(atPath: url.path),
              WallpaperImageValidation.isValidImage(at: url)
        else {
            return nil
        }
        if let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]),
           values.isSymbolicLink == true
        {
            return nil
        }
        return url
    }

    @discardableResult
    func save(downloadedFileURL: URL, for item: WallpaperItem) throws -> WallpaperItem {
        guard WallpaperImageValidation.isValidImage(at: downloadedFileURL) else {
            throw WallpaperStoreError.invalidImage
        }

        let extensionName = safeExtension(item.fileExtension)
        let fileName = item.localFileName ?? "wallpaper-\(UUID().uuidString).\(extensionName)"
        guard isSafeFileName(fileName) else { throw WallpaperStoreError.invalidFilename }
        let destinationURL = directoryURL.appendingPathComponent(fileName, isDirectory: false)
        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        try fileManager.copyItem(at: downloadedFileURL, to: destinationURL)

        var savedItem = item
        savedItem.localFileName = fileName
        try upsert(savedItem)
        return savedItem
    }

    func delete(_ item: WallpaperItem) throws {
        if let fileName = item.localFileName {
            guard isSafeFileName(fileName) else { throw WallpaperStoreError.invalidFilename }
            let fileURL = directoryURL.appendingPathComponent(fileName, isDirectory: false)
            guard fileURL.deletingLastPathComponent().standardizedFileURL == directoryURL.standardizedFileURL else {
                throw WallpaperStoreError.invalidFilename
            }
            if fileManager.fileExists(atPath: fileURL.path) {
                try fileManager.removeItem(at: fileURL)
            }
        }

        var items = try itemsForWriting()
        items.removeAll { $0.id == item.id }
        try file.writeOrThrow(items)
    }

    func upsert(_ item: WallpaperItem) throws {
        var items = try itemsForWriting()
        if let existing = items.first(where: { $0.id == item.id }) {
            var merged = item
            merged.localFileName = item.localFileName ?? existing.localFileName
            items.removeAll { $0.id == item.id }
            if merged.isFavorite || merged.localFileName != nil {
                items.insert(merged, at: 0)
            }
        } else {
            if item.isFavorite || item.localFileName != nil {
                items.insert(item, at: 0)
            }
        }
        try file.writeOrThrow(items)
    }

    private func itemsForWriting() throws -> [WallpaperItem] {
        try file.readForWriting(default: [])
    }

    private func isSafeFileName(_ fileName: String) -> Bool {
        let prefix = "wallpaper-"
        let components = fileName.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard fileName.hasPrefix(prefix),
              components.count == 2,
              UUID(uuidString: String(components[0].dropFirst(prefix.count))) != nil,
              !components[1].isEmpty
        else {
            return false
        }
        return true
    }

    private func safeExtension(_ value: String) -> String {
        let filtered = value.lowercased().filter { $0.isLetter || $0.isNumber }
        return filtered.isEmpty ? "jpg" : String(filtered.prefix(8))
    }
}

enum WallpaperStoreError: LocalizedError, Equatable {
    case invalidImage
    case invalidFilename

    var errorDescription: String? {
        switch self {
        case .invalidImage: "文件不是有效的图片"
        case .invalidFilename: "壁纸文件名无效"
        }
    }
}

final class WallpaperDownloadService: @unchecked Sendable {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    static func isAllowedDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
            return false
        }
        return host == "wallhaven.cc"
            || host.hasSuffix(".wallhaven.cc")
            || host == "qhimg.com"
            || host.hasSuffix(".qhimg.com")
            || host.hasSuffix(".shanhutech.cn")
            || host == "upload.wikimedia.org"
            || host.hasSuffix(".wikimedia.org")
            || host.hasSuffix(".wikipedia.org")
    }

    func download(from url: URL) async throws -> URL {
        guard Self.isAllowedDownloadURL(url) else {
            throw WallpaperAPIError.invalidURL
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 45
        let (temporaryURL, response) = try await session.download(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw WallpaperAPIError.invalidResponse
        }
        guard (200 ..< 300).contains(httpResponse.statusCode) else {
            throw WallpaperAPIError.httpStatus(httpResponse.statusCode)
        }
        return temporaryURL
    }
}
