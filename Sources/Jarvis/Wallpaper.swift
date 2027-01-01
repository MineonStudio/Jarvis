import AppKit
import Foundation
import ImageIO

enum WallpaperSource: String, CaseIterable, Codable, Hashable, Identifiable {
    case wallhaven
    /// Kept only for decoding previously saved library records.
    case qihoo
    /// Kept for decoding older local-library records.
    case wikimedia
    /// Kept for decoding older local-library records.
    case local

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .wallhaven: "Wallhaven"
        case .qihoo: "360壁纸"
        case .wikimedia: "Wikimedia"
        case .local: "本地"
        }
    }

    var icon: String {
        switch self {
        case .wallhaven: "photo.on.rectangle.angled"
        case .qihoo: "photo.stack"
        case .wikimedia: "globe"
        case .local: "folder"
        }
    }

    /// Wallhaven is the only online catalog. Other cases decode saved records.
    static var onlineGalleryCases: [WallpaperSource] {
        [.wallhaven]
    }
}

enum WallpaperResolution: String, CaseIterable, Codable, Hashable, Identifiable {
    case any
    case hd
    case fullHD
    case wuxga
    case uwfhd
    case qHD
    case uwqhd
    case uhd
    case fiveK
    case superUltrawide
    case eightK
    case custom

    static let galleryCases: [Self] = [.any, .qHD, .uwqhd, .uhd, .fiveK, .superUltrawide, .eightK]

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .any: "不限分辨率"
        case .hd: "720p 及以上"
        case .fullHD: "1080p 及以上"
        case .wuxga: "1920 × 1200 及以上"
        case .uwfhd: "2560 × 1080 及以上"
        case .qHD: "2K 及以上"
        case .uwqhd: "3440 × 1440 及以上"
        case .uhd: "4K 及以上"
        case .fiveK: "5K 及以上"
        case .superUltrawide: "5120 × 1440 及以上"
        case .eightK: "8K 及以上"
        case .custom: "自定义"
        }
    }

    var shortTitle: String {
        switch self {
        case .any: "不限"
        case .hd: "720p+"
        case .fullHD: "1080p"
        case .wuxga: "1920×1200"
        case .uwfhd: "2560×1080"
        case .qHD: "2K"
        case .uwqhd: "3440×1440"
        case .uhd: "4K"
        case .fiveK: "5K"
        case .superUltrawide: "5120×1440"
        case .eightK: "8K"
        case .custom: "自定义"
        }
    }

    var minimumResolution: String? {
        switch self {
        case .any: nil
        case .hd: "1280x720"
        case .fullHD: "1920x1080"
        case .wuxga: "1920x1200"
        case .uwfhd: "2560x1080"
        case .qHD: "2560x1440"
        case .uwqhd: "3440x1440"
        case .uhd: "3840x2160"
        case .fiveK: "5120x2880"
        case .superUltrawide: "5120x1440"
        case .eightK: "7680x4320"
        case .custom: nil
        }
    }
}

enum WallpaperRatio: String, CaseIterable, Codable, Hashable, Identifiable {
    case any
    case landscape
    case portrait
    case square
    case sixteenByNine
    case sixteenByTen
    case twentyOneByNine
    case thirtyTwoByNine
    case nineBySixteen
    case tenBySixteen
    case fortyEightByNine
    case nineByEighteen
    case threeByTwo
    case fourByThree
    case fiveByFour

    static var galleryCases: [Self] {
        allCases.filter { ![.landscape, .portrait, .square].contains($0) }
    }

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .any: "不限比例"
        case .landscape: "横屏"
        case .portrait: "竖屏"
        case .square: "方形"
        case .sixteenByNine: "16:9"
        case .sixteenByTen: "16:10"
        case .twentyOneByNine: "21:9"
        case .thirtyTwoByNine: "32:9"
        case .nineBySixteen: "9:16"
        case .tenBySixteen: "10:16"
        case .fortyEightByNine: "48:9"
        case .nineByEighteen: "9:18"
        case .threeByTwo: "3:2"
        case .fourByThree: "4:3"
        case .fiveByFour: "5:4"
        }
    }

    var apiValue: String? {
        switch self {
        case .any: nil
        case .landscape: "16x9,16x10,21x9,32x9,48x9,3x2,4x3,5x4"
        case .portrait: "9x16,10x16,9x18"
        case .square: "1x1"
        case .sixteenByNine: "16x9"
        case .sixteenByTen: "16x10"
        case .twentyOneByNine: "21x9"
        case .thirtyTwoByNine: "32x9"
        case .nineBySixteen: "9x16"
        case .tenBySixteen: "10x16"
        case .fortyEightByNine: "48x9"
        case .nineByEighteen: "9x18"
        case .threeByTwo: "3x2"
        case .fourByThree: "4x3"
        case .fiveByFour: "5x4"
        }
    }
}

enum WallpaperSorting: String, CaseIterable, Codable, Hashable, Identifiable {
    case toplist
    case dateAdded
    case relevance
    case views
    case favorites
    case random

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .toplist: "热门榜"
        case .dateAdded: "最新"
        case .relevance: "相关"
        case .views: "浏览量"
        case .favorites: "收藏数"
        case .random: "随机"
        }
    }

    var apiValue: String {
        switch self {
        case .toplist: "toplist"
        case .dateAdded: "date_added"
        case .relevance: "relevance"
        case .views: "views"
        case .favorites: "favorites"
        case .random: "random"
        }
    }
}

enum WallpaperPurityPreset: String, CaseIterable, Hashable, Identifiable {
    case automatic = "auto"
    case sfw = "110"
    case nsfw = "001"

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .automatic: "自动纯度"
        case .sfw: "SFW"
        case .nsfw: "NSFW"
        }
    }

    var purities: Set<WallpaperPurity>? {
        switch self {
        case .automatic: nil
        case .sfw: [.sfw, .sketchy]
        case .nsfw: [.nsfw]
        }
    }
}

enum WallpaperPurity: String, CaseIterable, Hashable, Identifiable {
    case sfw
    case sketchy
    case nsfw

    var id: String {
        rawValue
    }
}

enum WallpaperTopRange: String, CaseIterable, Hashable, Identifiable {
    case day
    case threeDays
    case week
    case month
    case threeMonths
    case sixMonths
    case year

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .day: "最近 1 天"
        case .threeDays: "最近 3 天"
        case .week: "最近 1 周"
        case .month: "最近 1 个月"
        case .threeMonths: "最近 3 个月"
        case .sixMonths: "最近 6 个月"
        case .year: "最近 1 年"
        }
    }

    var apiValue: String {
        switch self {
        case .day: "1d"
        case .threeDays: "3d"
        case .week: "1w"
        case .month: "1M"
        case .threeMonths: "3M"
        case .sixMonths: "6M"
        case .year: "1y"
        }
    }
}

enum WallpaperColor: String, CaseIterable, Hashable, Identifiable {
    case darkRed = "660000"
    case red = "990000"
    case crimson = "cc0000"
    case lightRed = "cc3333"
    case pink = "ea4c88"
    case darkPurple = "993399"
    case purple = "663399"
    case indigo = "333399"
    case blue = "0066cc"
    case cyan = "0099cc"
    case turquoise = "66cccc"
    case lime = "77cc33"
    case green = "669900"
    case darkGreen = "336600"
    case olive = "666600"
    case yellowGreen = "999900"
    case yellow = "cccc33"
    case brightYellow = "ffff00"
    case amber = "ffcc33"
    case orange = "ff9900"
    case darkOrange = "ff6600"
    case ochre = "cc6633"
    case brown = "996633"
    case darkBrown = "663300"
    case black = "000000"
    case gray = "999999"
    case lightGray = "cccccc"
    case white = "ffffff"
    case slate = "424153"

    static var galleryCases: [Self] {
        allCases.filter { $0.title.count == 1 }
    }

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .darkRed: "深红"
        case .red: "红"
        case .crimson: "猩红"
        case .lightRed: "浅红"
        case .pink: "粉"
        case .darkPurple: "深紫"
        case .purple: "紫"
        case .indigo: "靛蓝"
        case .blue: "蓝"
        case .cyan: "青"
        case .turquoise: "青绿"
        case .lime: "黄绿"
        case .green: "绿"
        case .darkGreen: "深绿"
        case .olive: "橄榄绿"
        case .yellowGreen: "黄绿"
        case .yellow: "黄"
        case .brightYellow: "亮黄"
        case .amber: "琥珀"
        case .orange: "橙"
        case .darkOrange: "深橙"
        case .ochre: "赭色"
        case .brown: "棕"
        case .darkBrown: "深棕"
        case .black: "黑"
        case .gray: "灰"
        case .lightGray: "浅灰"
        case .white: "白"
        case .slate: "石板灰"
        }
    }
}

enum WallpaperLibraryMode: String, CaseIterable, Identifiable {
    case online
    case downloaded
    case favorites

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .online: "在线图库"
        case .downloaded: "已下载"
        case .favorites: "我的收藏"
        }
    }
}

struct WallpaperSearchFilters: Equatable {
    var resolution: WallpaperResolution = .any
    var ratio: WallpaperRatio = .any
    var sorting: WallpaperSorting = .dateAdded
    var tag: String = ""
    var purities: Set<WallpaperPurity>?
    var topRange: WallpaperTopRange = .month
    var color: WallpaperColor?
    var customMinimumResolution: String?
    var randomSeed: String = ""
}

enum WallpaperSettingTarget: String, CaseIterable, Codable, Hashable, Identifiable {
    case desktop
    case lockScreen
    case both

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .desktop: "仅桌面壁纸"
        case .lockScreen: "仅锁屏壁纸"
        case .both: "桌面 + 锁屏"
        }
    }

    var icon: String {
        switch self {
        case .desktop: "macwindow"
        case .lockScreen: "lock"
        case .both: "macwindow.on.rectangle"
        }
    }

    var requiresLockScreen: Bool {
        self == .lockScreen || self == .both
    }
}

struct WallpaperItem: Codable, Equatable, Hashable, Identifiable, Sendable {
    let id: String
    let source: WallpaperSource
    let sourceID: String
    let title: String
    let previewURL: URL
    let originalURL: URL
    let sourcePageURL: URL?
    let authorName: String?
    let authorURL: URL?
    let width: Int
    let height: Int
    let fileExtension: String
    let licenseName: String?
    let licenseURL: URL?
    var isFavorite: Bool
    var localFileName: String?

    var resolutionDescription: String {
        guard width > 0, height > 0 else { return "未知尺寸" }
        return "\(width) × \(height)"
    }
}

struct WallpaperPage {
    let items: [WallpaperItem]
    let page: Int
    let hasNextPage: Bool
}
