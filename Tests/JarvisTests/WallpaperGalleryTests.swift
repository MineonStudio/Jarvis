import AppKit
@testable import Jarvis
import XCTest

extension WallpaperTests {
    func testWallpaperSourceIsWallhavenAndKeepsLegacyLocalRecordsDecodable() {
        XCTAssertEqual(WallpaperSource.wallhaven.title, "Wallhaven")
        XCTAssertEqual(WallpaperSource.qihoo.title, "360壁纸")
        XCTAssertEqual(WallpaperSource.wikimedia.title, "Wikimedia")
        XCTAssertEqual(WallpaperSource.local.title, "本地")
        XCTAssertEqual(WallpaperSource.onlineGalleryCases, [.wallhaven])
    }

    func testWallpaperFiltersExposeWallhavenResolutionOptions() {
        XCTAssertEqual(WallpaperResolution.hd.minimumResolution, "1280x720")
        XCTAssertEqual(WallpaperResolution.fullHD.minimumResolution, "1920x1080")
        XCTAssertEqual(WallpaperResolution.wuxga.minimumResolution, "1920x1200")
        XCTAssertEqual(WallpaperResolution.uwfhd.minimumResolution, "2560x1080")
        XCTAssertEqual(WallpaperResolution.qHD.minimumResolution, "2560x1440")
        XCTAssertEqual(WallpaperResolution.uwqhd.minimumResolution, "3440x1440")
        XCTAssertEqual(WallpaperResolution.uhd.minimumResolution, "3840x2160")
        XCTAssertEqual(WallpaperResolution.fiveK.minimumResolution, "5120x2880")
        XCTAssertEqual(WallpaperResolution.superUltrawide.minimumResolution, "5120x1440")
        XCTAssertEqual(WallpaperResolution.eightK.minimumResolution, "7680x4320")
        XCTAssertNil(WallpaperResolution.any.minimumResolution)
    }

    func testWallpaperRatioAndTagFiltersExposeWallhavenQueries() throws {
        XCTAssertEqual(WallpaperRatio.landscape.apiValue, "16x9,16x10,21x9,32x9,48x9,3x2,4x3,5x4")
        XCTAssertEqual(WallpaperRatio.portrait.apiValue, "9x16,10x16,9x18")
        XCTAssertEqual(WallpaperRatio.square.apiValue, "1x1")
        XCTAssertNil(WallpaperRatio.any.apiValue)
        let url = try WallhavenWallpaperSource.searchURL(page: 1, filters: WallpaperSearchFilters(tag: " "))
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertFalse(items.contains { $0.name == "q" })
        XCTAssertEqual(
            WallpaperSorting.allCases.map(\.apiValue),
            ["toplist", "date_added", "relevance", "views", "favorites", "random"]
        )
    }

    @MainActor
    func testWallpaperDefaultsUseLatestSortingAndExpandedInitialBatch() {
        let filters = WallpaperSearchFilters()

        XCTAssertEqual(filters.sorting, .dateAdded)
        XCTAssertEqual(filters.sorting.title, "最新")
        XCTAssertEqual(filters.resolution, .any)
        XCTAssertEqual(WallpaperViewModel().selectedResolution, .any)
        XCTAssertEqual(WallpaperViewModel().selectedSource, .wallhaven)
        XCTAssertEqual(WallpaperViewModel.initialDisplayCount, 36)
    }

    func testWallpaperLibraryModesExposeOnlineDownloadedAndFavorites() {
        XCTAssertEqual(
            WallpaperLibraryMode.allCases.map(\.title),
            ["在线图库", "已下载", "我的收藏"]
        )
    }

    func testWallpaperDownloadsOnlyAllowWallhavenHTTPSHosts() throws {
        XCTAssertTrue(
            try WallpaperDownloadService.isAllowedDownloadURL(
                XCTUnwrap(URL(string: "https://w.wallhaven.cc/full/ab/wallhaven-abc.png"))
            )
        )
        XCTAssertTrue(
            try WallpaperDownloadService.isAllowedDownloadURL(
                XCTUnwrap(URL(string: "https://wallhaven.cc/image.png"))
            )
        )
        XCTAssertTrue(
            try WallpaperDownloadService.isAllowedDownloadURL(
                XCTUnwrap(URL(string: "https://p3.qhimg.com/bdr/__85/test.jpg"))
            )
        )
        XCTAssertTrue(
            try WallpaperDownloadService.isAllowedDownloadURL(
                XCTUnwrap(URL(string: "https://cdn-hsyq-static.shanhutech.cn/bizhi/test.jpg"))
            )
        )
        XCTAssertTrue(
            try WallpaperDownloadService.isAllowedDownloadURL(
                XCTUnwrap(URL(string: "https://upload.wikimedia.org/wikipedia/commons/a/ab/Test.jpg"))
            )
        )
        XCTAssertFalse(
            try WallpaperDownloadService.isAllowedDownloadURL(
                XCTUnwrap(URL(string: "http://w.wallhaven.cc/full/ab/wallhaven-abc.png"))
            )
        )
        XCTAssertFalse(
            try WallpaperDownloadService.isAllowedDownloadURL(
                XCTUnwrap(URL(string: "https://evil.example/payload.png"))
            )
        )
    }

    func testWallpaperHTTPRejectsHTMLOutagePagesEvenWithHTTP200() throws {
        let html = Data("<!DOCTYPE html><title>wallhaven.cc Status</title>".utf8)
        let response = try HTTPURLResponse(
            url: XCTUnwrap(URL(string: "https://wallhaven.cc/api/v1/search")),
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/html; charset=utf-8"]
        )
        XCTAssertThrowsError(
            try WallpaperHTTP.validate(response: XCTUnwrap(response), data: html)
        ) { error in
            XCTAssertEqual(error as? WallpaperAPIError, .invalidPayload)
        }
    }

    func testWallpaperHTTPAcceptsJSONPayloads() throws {
        let json = Data(#"{"data":[]}"#.utf8)
        let response = try HTTPURLResponse(
            url: XCTUnwrap(URL(string: "https://wallhaven.cc/api/v1/search")),
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )
        XCTAssertNoThrow(
            try WallpaperHTTP.validate(response: XCTUnwrap(response), data: json)
        )
    }

    @MainActor
    func testWallpaperRefreshUsesOnlyWallhaven() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-wallpaper-source-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WallpaperStore(directoryURL: directory)
        let unavailable = WallpaperViewModel(store: store, wallhavenSource: FailingWallpaperSource())
        await unavailable.refresh()
        XCTAssertNotNil(unavailable.errorMessage)
        XCTAssertTrue(unavailable.items.isEmpty)

        let url = try XCTUnwrap(URL(string: "https://w.wallhaven.cc/full/ab/wallhaven-abc123.jpg"))
        let item = WallpaperItem(
            id: "wallhaven:abc123", source: .wallhaven, sourceID: "abc123", title: "Wallhaven",
            previewURL: url, originalURL: url, sourcePageURL: nil, authorName: nil, authorURL: nil,
            width: 2560, height: 1440, fileExtension: "jpg", licenseName: nil, licenseURL: nil,
            isFavorite: false, localFileName: nil
        )
        let available = WallpaperViewModel(store: store, wallhavenSource: StubWallpaperSource(item: item))
        await available.refresh()
        XCTAssertEqual(available.selectedSource, .wallhaven)
        XCTAssertNil(available.errorMessage)
        XCTAssertEqual(available.items.map(\.id), [item.id])
    }

    func testGalleryFiltersOnlyExposeRequestedOptions() {
        XCTAssertEqual(WallpaperResolution.galleryCases, [.any, .qHD, .uwqhd, .uhd, .fiveK, .superUltrawide, .eightK])
        XCTAssertFalse(WallpaperRatio.galleryCases.contains(.landscape))
        XCTAssertFalse(WallpaperRatio.galleryCases.contains(.portrait))
        XCTAssertFalse(WallpaperRatio.galleryCases.contains(.square))
        XCTAssertTrue(WallpaperRatio.galleryCases.contains(.any))
        XCTAssertTrue(WallpaperRatio.galleryCases.contains(.sixteenByNine))
        XCTAssertEqual(WallpaperColor.galleryCases.map(\.title), ["红", "粉", "紫", "蓝", "青", "绿", "黄", "橙", "棕", "黑", "灰", "白"])
    }

    func testPreviouslySavedWallpaperSourcesRemainDecodable() throws {
        let decoder = JSONDecoder()
        for source in WallpaperSource.allCases {
            let data = try JSONEncoder().encode(source)
            XCTAssertEqual(try decoder.decode(WallpaperSource.self, from: data), source)
        }
    }

    func testWallpaperSkillUsesDesktopWallpaperName() {
        XCTAssertEqual(SkillID.wallpaper.title, "桌面壁纸技能")
        XCTAssertEqual(SkillID.wallpaper.navigationTitle, "桌面壁纸")
    }

    func testWallpaperSearchFiltersDefaultToUnrestrictedValues() {
        let filters = WallpaperSearchFilters()

        XCTAssertEqual(filters.resolution, .any)
        XCTAssertEqual(filters.ratio, .any)
        XCTAssertEqual(filters.resolution.title, "不限分辨率")
        XCTAssertEqual(filters.ratio.title, "不限比例")
    }

    func testWallhavenSearchURLContainsAllSelectedFilters() throws {
        let filters = WallpaperSearchFilters(
            resolution: .uwqhd,
            ratio: .twentyOneByNine,
            sorting: .dateAdded,
            tag: " cyberpunk "
        )
        let url = try WallhavenWallpaperSource.searchURL(page: 3, filters: filters)
        let queryItems = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let query = Dictionary(uniqueKeysWithValues: queryItems.map { ($0.name, $0.value) })

        XCTAssertEqual(query["categories"], "111")
        XCTAssertEqual(query["purity"], "110")
        XCTAssertEqual(query["atleast"], "3440x1440")
        XCTAssertEqual(query["ratios"], "21x9")
        XCTAssertEqual(query["sorting"], "date_added")
        XCTAssertEqual(query["q"], "cyberpunk")
        XCTAssertEqual(query["page"], "3")
    }

    func testWallpaperSettingTargetsHaveExpectedLockScreenSemantics() {
        XCTAssertFalse(WallpaperSettingTarget.desktop.requiresLockScreen)
        XCTAssertTrue(WallpaperSettingTarget.lockScreen.requiresLockScreen)
        XCTAssertTrue(WallpaperSettingTarget.both.requiresLockScreen)
        XCTAssertEqual(
            WallpaperSettingTarget.allCases.map(\.title),
            ["仅桌面壁纸", "仅锁屏壁纸", "桌面 + 锁屏"]
        )
    }

    func testWallhavenResponseDecodesSafeWallpaperMetadata() throws {
        let data = Data(
            """
            {
              "data": [
                {
                  "id": "abc123",
                  "url": "https://wallhaven.cc/w/abc123",
                  "path": "https://w.wallhaven.cc/ab/wallhaven-abc123.jpg",
                  "dimension_x": 2560,
                  "dimension_y": 1440,
                  "thumbs": {
                    "large": "https://th.wallhaven.cc/lg/ab/abc123.jpg",
                    "original": "https://th.wallhaven.cc/orig/ab/abc123.jpg"
                  },
                  "uploader": {
                    "username": "tester"
                  }
                }
              ],
              "meta": {
                "current_page": 1,
                "last_page": 2
              }
            }
            """.utf8
        )

        let page = try WallhavenWallpaperSource.decode(data: data)
        let item = try XCTUnwrap(page.items.first)

        XCTAssertEqual(item.id, "wallhaven:abc123")
        XCTAssertEqual(item.authorName, "tester")
        XCTAssertEqual(item.resolutionDescription, "2560 × 1440")
        XCTAssertEqual(item.sourcePageURL?.absoluteString, "https://wallhaven.cc/w/abc123")
        XCTAssertEqual(
            item.previewURL.absoluteString,
            "https://th.wallhaven.cc/orig/ab/abc123.jpg"
        )
        XCTAssertTrue(page.hasNextPage)
    }
}

private struct FailingWallpaperSource: WallpaperSourceProviding {
    func search(page _: Int, filters _: WallpaperSearchFilters) async throws -> WallpaperPage {
        throw WallpaperAPIError.invalidPayload
    }
}

private struct StubWallpaperSource: WallpaperSourceProviding {
    let item: WallpaperItem

    func search(page _: Int, filters _: WallpaperSearchFilters) async throws -> WallpaperPage {
        WallpaperPage(items: [item], page: 1, hasNextPage: false)
    }
}
