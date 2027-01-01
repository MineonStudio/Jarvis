import AppKit
import Foundation

enum DesktopWallpaperServiceError: LocalizedError, Equatable {
    case noScreens
    case lockScreenUnavailable
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .noScreens: "没有找到可设置的显示器"
        case .lockScreenUnavailable: "无法单独更换锁屏背景，请选择同步桌面与锁屏"
        case let .failed(message): "桌面壁纸设置失败：\(message)"
        }
    }
}

@MainActor
struct DesktopWallpaperService {
    private let screensProvider: () -> [NSScreen]
    private let getImage: (NSScreen) -> URL?
    private let setImage: (URL, NSScreen, [NSWorkspace.DesktopImageOptionKey: Any]) throws -> Void

    init(
        screensProvider: @escaping () -> [NSScreen] = { NSScreen.screens },
        getImage: @escaping (NSScreen) -> URL? = { NSWorkspace.shared.desktopImageURL(for: $0) },
        setImage: @escaping (URL, NSScreen, [NSWorkspace.DesktopImageOptionKey: Any]) throws -> Void = { imageURL, screen, options in
            try NSWorkspace.shared.setDesktopImageURL(imageURL, for: screen, options: options)
        }
    ) {
        self.screensProvider = screensProvider
        self.getImage = getImage
        self.setImage = setImage
    }

    var hasScreens: Bool {
        !screensProvider().isEmpty
    }

    func isApplied(imageURL: URL) -> Bool {
        let screens = screensProvider()
        return !screens.isEmpty && screens.allSatisfy {
            getImage($0)?.standardizedFileURL.resolvingSymlinksInPath()
                == imageURL.standardizedFileURL.resolvingSymlinksInPath()
        }
    }

    func apply(imageURL: URL, target: WallpaperSettingTarget) throws {
        guard !target.requiresLockScreen else {
            throw DesktopWallpaperServiceError.lockScreenUnavailable
        }

        let screens = screensProvider()
        guard !screens.isEmpty else {
            throw DesktopWallpaperServiceError.noScreens
        }

        guard imageURL.isFileURL,
              FileManager.default.fileExists(atPath: imageURL.path)
        else {
            throw DesktopWallpaperServiceError.failed("壁纸文件不存在或不是本地文件")
        }

        let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
            .imageScaling: NSNumber(value: NSImageScaling.scaleProportionallyUpOrDown.rawValue),
            .allowClipping: true
        ]
        var previous: [(screen: NSScreen, url: URL?, options: [NSWorkspace.DesktopImageOptionKey: Any])] = []

        do {
            for screen in screens {
                previous.append(
                    (
                        screen: screen,
                        url: getImage(screen),
                        options: NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
                    )
                )
                try setImage(imageURL, screen, options)
            }
        } catch {
            for item in previous {
                guard let previousURL = item.url else { continue }
                do {
                    try setImage(previousURL, item.screen, item.options)
                } catch {
                    // #27：多屏回滚某一屏失败不能吞——用户会看到几屏新壁纸几屏旧壁纸，
                    // 记下来才能定位是哪块屏。继续回滚其余屏幕。
                    JarvisLog.error(
                        category: .window,
                        event: "wallpaper.rollback.failed",
                        error: error,
                        fields: ["screen": item.screen.localizedName]
                    )
                }
            }
            throw DesktopWallpaperServiceError.failed(error.localizedDescription)
        }
    }
}

/// Keep the public desktop-only path separate so it cannot overwrite a shared configuration.
@MainActor
struct WallpaperSystemService {
    private let desktopWallpaperService: DesktopWallpaperService
    private let stableWallpaperDirectoryURL: URL
    private let sync: WallpaperSync

    init(
        desktopWallpaperService: DesktopWallpaperService? = nil,
        fileManager: FileManager = .default,
        stableWallpaperDirectoryURL: URL? = nil,
        sync: WallpaperSync = WallpaperSync()
    ) {
        self.sync = sync
        self.desktopWallpaperService = desktopWallpaperService ?? DesktopWallpaperService()
        self.stableWallpaperDirectoryURL = stableWallpaperDirectoryURL ?? fileManager
            .homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
            .appendingPathComponent(JarvisAppIdentity.dataDirectoryName, isDirectory: true)
            .appendingPathComponent("SystemWallpaper", isDirectory: true)
    }

    func apply(imageURL: URL, target: WallpaperSettingTarget) async throws {
        guard target != .lockScreen else {
            throw DesktopWallpaperServiceError.lockScreenUnavailable
        }
        let stableURL = try await WallpaperFile.prepare(
            imageURL, in: stableWallpaperDirectoryURL
        )
        try Task.checkCancellation()
        if target == .both {
            guard desktopWallpaperService.hasScreens else {
                throw DesktopWallpaperServiceError.noScreens
            }
            try await sync.apply(stableURL) { desktopWallpaperService.isApplied(imageURL: stableURL) }
            JarvisLog.info(category: .window, event: "wallpaper.sync.verified")
            return
        }
        try desktopWallpaperService.apply(imageURL: stableURL, target: .desktop)
        // Give the system time to accept the request; a successful setter alone
        // does not establish that the selected image became the desktop image.
        for _ in 0 ..< 5 {
            try await Task.sleep(for: .milliseconds(200))
            if desktopWallpaperService.isApplied(imageURL: stableURL) {
                JarvisLog.info(category: .window, event: "wallpaper.apply.verified", fields: ["imagePath": stableURL.path])
                return
            }
        }
        throw DesktopWallpaperServiceError.failed("系统未确认选中的图片，请在系统设置的“墙纸”中检查")
    }
}
