import Foundation

enum ClipboardCacheCategory: String, CaseIterable, Identifiable {
    case all
    case favorites
    case text
    case image
    case file
    case video

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .all: "全部"
        case .favorites: "收藏"
        case .text: "文本"
        case .image: "图片"
        case .file: "文件"
        case .video: "视频"
        }
    }

    func matches(_ item: ClipboardItem) -> Bool {
        switch self {
        case .all: true
        case .favorites: item.isPinned
        case .text: item.kind == .text
        case .image: item.kind == .image
        case .file: item.kind == .file
        case .video: item.kind == .video
        }
    }
}

enum ClipboardCacheCleanupPeriod: String, CaseIterable, Identifiable {
    case never
    case threeDays
    case sevenDays
    case oneMonth
    case halfYear

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .never: "不自动清理"
        case .threeDays: "超过 3 天"
        case .sevenDays: "超过 7 天"
        case .oneMonth: "超过 1 个月"
        case .halfYear: "超过半年"
        }
    }

    var interval: TimeInterval {
        switch self {
        case .never: .infinity
        case .threeDays: 3 * 24 * 60 * 60
        case .sevenDays: 7 * 24 * 60 * 60
        case .oneMonth: 30 * 24 * 60 * 60
        case .halfYear: 182 * 24 * 60 * 60
        }
    }

    var cutoffDate: Date? {
        guard self != .never else { return nil }
        return Date().addingTimeInterval(-interval)
    }
}

enum SharedCacheAdmission {
    static func allows(usedBytes: Int64, capacityBytes: Int64, incomingBytes: Int64) -> Bool {
        guard incomingBytes >= 0, capacityBytes > 0 else { return false }
        guard usedBytes <= capacityBytes else { return false }
        return incomingBytes <= capacityBytes - usedBytes
    }

    /// 一次截图会落两份：历史 PNG，以及被整文件替换的 latest-screenshot.png。
    /// 旧的 latest 不计入占用；正在覆盖的那张历史图从占用里扣掉。
    static func screenshotSaveFits(
        clipboardBytes: Int64,
        historyBytes: Int64,
        replacingHistoryBytes: Int64,
        imageBytes: Int64,
        capacityBytes: Int64
    ) -> Bool {
        guard imageBytes >= 0 else { return false }
        let (incoming, overflowed) = imageBytes.multipliedReportingOverflow(by: 2)
        if overflowed {
            return false
        }
        let retainedHistory = max(0, historyBytes - max(0, replacingHistoryBytes))
        let retained = max(0, clipboardBytes) + retainedHistory
        return allows(
            usedBytes: retained,
            capacityBytes: capacityBytes,
            incomingBytes: incoming
        )
    }
}

struct ClipboardCacheUsage: Equatable, Sendable {
    let usedBytes: Int64
    let capacityBytes: Int64
    let fileCount: Int
    var clipboardBytes: Int64 = 0
    var screenshotBytes: Int64 = 0

    var fraction: Double {
        guard capacityBytes > 0 else { return 1 }
        guard usedBytes < capacityBytes else { return 1 }
        return max(Double(usedBytes) / Double(capacityBytes), 0)
    }
}

struct ClipboardCacheAudit: Codable, Equatable, Sendable {
    let historyCount: Int
    let referenceCount: Int
    let missingReferenceCount: Int
    let missingByKind: [String: Int]
    let missingByReferenceType: [String: Int]
    let unusableRecordCount: Int
    let cacheFileCount: Int
    let cacheBytes: Int64
    let capacityBytes: Int64

    var usableRecordCount: Int {
        max(historyCount - unusableRecordCount, 0)
    }

    func logFields(autoCleanupEnabled: Bool) -> [String: String] {
        [
            "historyCount": String(historyCount),
            "referenceCount": String(referenceCount),
            "missingReferenceCount": String(missingReferenceCount),
            "missingByKind": missingByKind
                .sorted { $0.key < $1.key }
                .map { "\($0.key):\($0.value)" }
                .joined(separator: ","),
            "missingByReferenceType": missingByReferenceType
                .sorted { $0.key < $1.key }
                .map { "\($0.key):\($0.value)" }
                .joined(separator: ","),
            "usableRecordCount": String(usableRecordCount),
            "unusableRecordCount": String(unusableRecordCount),
            "cacheFileCount": String(cacheFileCount),
            "cacheBytes": String(cacheBytes),
            "capacityBytes": String(capacityBytes),
            "autoCleanupEnabled": String(autoCleanupEnabled)
        ]
    }
}

struct ClipboardCacheMigration {
    let items: [ClipboardItem]
    let legacyPaths: [String]
}
