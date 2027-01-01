import AppKit
import Foundation
import ImageIO

@MainActor
final class WallpaperViewModel: ObservableObject {
    static let initialDisplayCount = 36
    private static let loadMoreDisplayCount = 24

    let selectedSource: WallpaperSource = .wallhaven
    @Published var selectedResolution: WallpaperResolution = .any
    @Published var selectedRatio: WallpaperRatio = .any
    @Published var selectedSorting: WallpaperSorting = .dateAdded
    @Published var selectedPurityPreset: WallpaperPurityPreset = .automatic
    @Published var selectedTopRange: WallpaperTopRange = .month
    @Published var selectedColor: WallpaperColor?
    @Published var customMinimumResolution = ""
    @Published var randomSeed = ""
    @Published var selectedTag = ""
    @Published private(set) var items: [WallpaperItem] = []
    @Published private(set) var library: [WallpaperItem] = []
    @Published private(set) var favorites: [WallpaperItem] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isLoadingMore = false
    @Published private(set) var hasNextPage = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var loadMoreErrorMessage: String?
    @Published private(set) var downloadingIDs: Set<String> = []
    @Published private(set) var appliedWallpaperID: String?

    private var isApplyingWallpaper = false
    private var searchGeneration = 0
    let store: WallpaperStore
    private let wallhavenSource: any WallpaperSourceProviding
    private let downloader: WallpaperDownloadService
    private let wallpaperSystemService: WallpaperSystemService
    private var currentPage = 1
    private var currentFilters = WallpaperSearchFilters()
    private var bufferedItems: [WallpaperItem] = []
    private var canFetchMorePages = false

    init(
        store: WallpaperStore = WallpaperStore(),
        wallhavenSource: any WallpaperSourceProviding = WallhavenWallpaperSource(),
        downloader: WallpaperDownloadService = WallpaperDownloadService(),
        desktopWallpaperService: DesktopWallpaperService? = nil,
        wallpaperSystemService: WallpaperSystemService? = nil
    ) {
        self.store = store
        self.wallhavenSource = wallhavenSource
        self.downloader = downloader
        let desktopService = desktopWallpaperService ?? DesktopWallpaperService()
        self.wallpaperSystemService = wallpaperSystemService ?? WallpaperSystemService(
            desktopWallpaperService: desktopService,
            stableWallpaperDirectoryURL: store.directoryURL.appendingPathComponent(
                "SystemWallpaper",
                isDirectory: true
            )
        )
        library = store.load()
        favorites = store.loadFavorites()
    }

    func refresh() async {
        searchGeneration += 1
        let generation = searchGeneration
        isLoading = true
        isLoadingMore = false
        errorMessage = nil
        loadMoreErrorMessage = nil
        currentPage = 1
        currentFilters = currentSearchFilters
        defer {
            if generation == searchGeneration {
                isLoading = false
            }
        }

        do {
            var page = try await fetchPage(page: 1, filters: currentFilters)
            var loadedItems = mergeWithSavedItems(page.items)

            while loadedItems.count < Self.initialDisplayCount, page.hasNextPage {
                guard generation == searchGeneration else { return }
                page = try await fetchPage(page: page.page + 1, filters: currentFilters)
                loadedItems.append(contentsOf: mergeWithSavedItems(page.items))
            }

            guard generation == searchGeneration else { return }
            items = Array(loadedItems.prefix(Self.initialDisplayCount))
            bufferedItems = Array(loadedItems.dropFirst(items.count))
            currentPage = page.page
            canFetchMorePages = page.hasNextPage
            hasNextPage = !bufferedItems.isEmpty || canFetchMorePages
        } catch {
            guard generation == searchGeneration else { return }
            items = []
            bufferedItems = []
            canFetchMorePages = false
            hasNextPage = false
            errorMessage = error.localizedDescription
        }
    }

    func loadMore() async {
        guard !isLoading, !isLoadingMore, hasNextPage else { return }
        let generation = searchGeneration
        isLoadingMore = true
        loadMoreErrorMessage = nil
        defer {
            if generation == searchGeneration {
                isLoadingMore = false
            }
        }

        do {
            var nextItems = Array(bufferedItems.prefix(Self.loadMoreDisplayCount))
            var nextBufferedItems = Array(bufferedItems.dropFirst(nextItems.count))
            var nextPage = currentPage
            var nextCanFetchMorePages = canFetchMorePages

            while nextItems.count < Self.loadMoreDisplayCount, nextCanFetchMorePages {
                let page = try await fetchPage(
                    page: nextPage + 1,
                    filters: currentFilters
                )
                nextPage = page.page
                let pageItems = mergeWithSavedItems(page.items)
                let remainingCount = Self.loadMoreDisplayCount - nextItems.count
                nextItems.append(contentsOf: pageItems.prefix(remainingCount))
                nextBufferedItems.append(contentsOf: pageItems.dropFirst(remainingCount))
                nextCanFetchMorePages = page.hasNextPage
            }

            guard generation == searchGeneration else { return }
            items.append(contentsOf: nextItems)
            bufferedItems = nextBufferedItems
            currentPage = nextPage
            canFetchMorePages = nextCanFetchMorePages
            hasNextPage = !bufferedItems.isEmpty || canFetchMorePages
        } catch {
            guard generation == searchGeneration else { return }
            loadMoreErrorMessage = error.localizedDescription
        }
    }

    func refreshLibrary() {
        library = store.load()
        favorites = store.loadFavorites()
        items = mergeWithSavedItems(items)
    }

    @discardableResult
    func toggleFavorite(_ item: WallpaperItem) -> WallpaperItem? {
        var updated = item
        updated.isFavorite.toggle()
        do {
            try store.upsert(updated)
            items = items.map { currentItem in
                guard currentItem.id == updated.id else { return currentItem }
                var refreshedItem = currentItem
                refreshedItem.isFavorite = updated.isFavorite
                return refreshedItem
            }
            refreshLibrary()
            return updated
        } catch {
            errorMessage = JarvisFeedbackCopy.favoriteFailed
            return nil
        }
    }

    @discardableResult
    func delete(_ item: WallpaperItem) -> Bool {
        do {
            try store.delete(item)
            refreshLibrary()
            return true
        } catch {
            errorMessage = JarvisFeedbackCopy.deleteFailed
            return false
        }
    }

    func localURL(for item: WallpaperItem) -> URL? {
        store.localURL(for: item)
    }

    func isDownloading(_ item: WallpaperItem) -> Bool {
        downloadingIDs.contains(item.id)
    }

    func isApplied(_ item: WallpaperItem) -> Bool {
        appliedWallpaperID == item.id
    }

    func downloadAndApply(
        _ item: WallpaperItem,
        target: WallpaperSettingTarget
    ) async -> String {
        guard !isApplyingWallpaper, !downloadingIDs.contains(item.id) else { return JarvisFeedbackCopy.wallpaperBusy }
        isApplyingWallpaper = true
        downloadingIDs.insert(item.id)
        defer {
            downloadingIDs.remove(item.id)
            isApplyingWallpaper = false
        }

        do {
            let savedItem: WallpaperItem
            if store.localURL(for: item) != nil {
                savedItem = item
            } else {
                let temporaryURL = try await downloader.download(from: item.originalURL)
                defer { try? FileManager.default.removeItem(at: temporaryURL) }
                savedItem = try store.save(downloadedFileURL: temporaryURL, for: item)
            }

            guard let localURL = store.localURL(for: savedItem) else {
                return JarvisFeedbackCopy.wallpaperFileUnavailable
            }
            try await wallpaperSystemService.apply(imageURL: localURL, target: target)
            errorMessage = nil
            appliedWallpaperID = target == .both ? savedItem.id : nil
            refreshLibrary()
            return target == .both ? "已同步所有桌面与锁屏设置" : "已设为桌面壁纸"
        } catch {
            appliedWallpaperID = nil
            JarvisLog.error(
                category: .window,
                event: "wallpaper.apply.failed",
                error: error,
                fields: ["source": item.source.rawValue, "target": target.rawValue]
            )
            errorMessage = error.localizedDescription
            refreshLibrary()
            return "\(JarvisFeedbackCopy.applyFailed)：\(error.localizedDescription)"
        }
    }

    private var currentSearchFilters: WallpaperSearchFilters {
        WallpaperSearchFilters(
            resolution: selectedResolution,
            ratio: selectedRatio,
            sorting: selectedSorting,
            tag: selectedTag,
            purities: selectedPurityPreset.purities,
            topRange: selectedTopRange,
            color: selectedColor,
            customMinimumResolution: customMinimumResolution,
            randomSeed: randomSeed
        )
    }

    private func fetchPage(page: Int, filters: WallpaperSearchFilters) async throws -> WallpaperPage {
        try await wallhavenSource.search(page: page, filters: filters)
    }

    private func mergeWithSavedItems(_ incoming: [WallpaperItem]) -> [WallpaperItem] {
        var savedByID = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for favorite in favorites {
            savedByID[favorite.id] = favorite
        }
        return incoming.map { item in
            var merged = item
            guard let saved = savedByID[item.id] else {
                merged.isFavorite = false
                return merged
            }
            merged.isFavorite = saved.isFavorite
            merged.localFileName = saved.localFileName
            return merged
        }
    }
}

enum WallpaperImageLoader {
    private static let imageCache = JarvisThreadSafeImageCache(
        countLimit: 48,
        totalCostLimit: 64 * 1024 * 1024
    )

    static func purgeCache() {
        imageCache.removeAllObjects()
    }

    static func loadOriginal(url: URL) async -> NSImage? {
        let data: Data
        do {
            if url.isFileURL {
                data = try Data(contentsOf: url)
            } else {
                data = try await WallpaperHTTP.data(
                    for: WallpaperHTTP.request(url: url, timeout: 45),
                    session: .shared,
                    expectsJSON: false
                )
            }
        } catch {
            return nil
        }

        guard let image = NSImage(data: data),
              image.size.width > 0,
              image.size.height > 0
        else {
            return nil
        }
        return image
    }

    static func load(url: URL, maxPixelSize: Int = 512) async -> NSImage? {
        let cacheKey = "\(url.absoluteString)|\(maxPixelSize)" as NSString
        if let cached = imageCache.object(forKey: cacheKey) {
            return cached
        }

        let data: Data
        do {
            if url.isFileURL {
                data = try Data(contentsOf: url)
            } else {
                let (remoteData, response) = try await URLSession.shared.data(from: url)
                guard let httpResponse = response as? HTTPURLResponse,
                      (200 ..< 300).contains(httpResponse.statusCode)
                else {
                    return nil
                }
                data = remoteData
            }
        } catch {
            return nil
        }

        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(
                  source,
                  0,
                  [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
                  ] as CFDictionary
              )
        else {
            return nil
        }

        let image = NSImage(
            cgImage: cgImage,
            size: NSSize(width: cgImage.width, height: cgImage.height)
        )
        imageCache.setObject(
            image,
            forKey: cacheKey,
            cost: max(1, cgImage.bytesPerRow * cgImage.height)
        )
        return image
    }
}
