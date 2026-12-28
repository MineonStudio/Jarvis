import AppKit
import CryptoKit

/// Keep a content-addressed copy outside the deletable gallery. Image I/O and
/// hashing can take a noticeable time for a large original.
enum WallpaperFile {
    @concurrent
    static func prepare(_ source: URL, in directory: URL) async throws -> URL {
        let fileManager = FileManager.default
        guard source.isFileURL, WallpaperImageValidation.isValidImage(at: source) else {
            throw WallpaperStoreError.invalidImage
        }
        let data = try Data(contentsOf: source, options: .mappedIfSafe)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let ext = source.pathExtension.lowercased().filter { $0.isLetter || $0.isNumber }
        let url = directory.appendingPathComponent("wallpaper-\(digest).\(ext.isEmpty ? "jpg" : ext)")
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: url.path) {
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true else { throw WallpaperStoreError.invalidImage }
            if try Data(contentsOf: url, options: .mappedIfSafe) == data {
                return url
            }
        }
        try data.write(to: url, options: .atomic)
        return url
    }
}

/// macOS 26/27 stores one shared choice when "Show on all Spaces" is enabled.
/// Idle is the screen saver shown over a locked session. It is not a login screen API.
struct WallpaperIndex {
    private typealias Record = [String: Any]
    private static let imageProvider = "com.apple.wallpaper.choice.image"
    private let root: Record

    init(data: Data) throws {
        guard let record = try PropertyListSerialization.propertyList(from: data, format: nil) as? Record,
              let defaults = record["SystemDefault"] as? Record,
              let type = defaults["Type"] as? String, ["individual", "linked", "desktop", "idle"].contains(type),
              defaults["Desktop"] is Record || defaults["Linked"] is Record,
              record["Spaces"] is Record, record["Displays"] is Record
        else { throw DesktopWallpaperServiceError.failed("无法识别系统墙纸配置，已保留原设置") }
        root = record
    }

    func synchronized(to url: URL, now: Date = Date()) throws -> Data {
        let configuration = try Self.encode(["type": "imageFile", "url": ["relative": url.absoluteString]])
        let options = try Self.encode(["values": ["placement": ["picker": ["_0": ["id": "Crop"]]]]])
        let choice: Record = ["Configuration": configuration, "Files": [Any](), "Provider": Self.imageProvider]
        let content: Record = ["Choices": [choice], "Shuffle": "$null", "EncodedOptionValues": options]
        let image: Record = ["Content": content, "LastSet": now, "LastUse": now]
        let shared: Record = ["Type": "individual", "Desktop": image, "Idle": image]
        var result = root
        result["AllSpacesAndDisplays"] = shared
        result["SystemDefault"] = shared
        // Local overrides otherwise take precedence when switching to an inactive Space.
        result["Spaces"] = Record()
        result["Displays"] = Record()
        return try Self.encode(result)
    }

    func matches(_ url: URL) -> Bool {
        guard (root["Spaces"] as? Record)?.isEmpty == true,
              (root["Displays"] as? Record)?.isEmpty == true else { return false }
        return ["AllSpacesAndDisplays", "SystemDefault"].allSatisfy { scope in
            guard let record = root[scope] as? Record,
                  record["Type"] as? String == "individual" else { return false }
            return ["Desktop", "Idle"].allSatisfy { key in
                guard let image = record[key] as? Record,
                      let content = image["Content"] as? Record,
                      let choices = content["Choices"] as? [Record], choices.count == 1,
                      let choice = choices.first, choice["Provider"] as? String == Self.imageProvider,
                      let data = choice["Configuration"] as? Data,
                      let config = try? PropertyListSerialization.propertyList(from: data, format: nil) as? Record,
                      config["type"] as? String == "imageFile",
                      let path = config["url"] as? [String: String],
                      let actual = path["relative"].flatMap(URL.init(string:)) else { return false }
                return actual.standardizedFileURL == url.standardizedFileURL
            }
        }
    }

    private static func encode(_ record: Record) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
    }
}

@MainActor
struct WallpaperSync {
    private static var inProgress: Set<URL> = []
    private static let agentID = "com.apple.wallpaper.agent"
    private static let agentPath = "/System/Library/CoreServices/WallpaperAgent.app/Contents/MacOS/WallpaperAgent"
    static var systemIndexURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
    }

    let indexURL: URL
    let reload: () async throws -> Void
    let pause: () async throws -> Void

    init(
        indexURL: URL = WallpaperSync.systemIndexURL,
        reload: @escaping () async throws -> Void = WallpaperSync.reloadAgent,
        pause: @escaping () async throws -> Void = { try await Task.sleep(for: .milliseconds(250)) }
    ) {
        self.indexURL = indexURL
        self.reload = reload
        self.pause = pause
    }

    func apply(_ image: URL, verifyDesktop: () -> Bool) async throws {
        guard !Self.inProgress.contains(indexURL) else {
            throw DesktopWallpaperServiceError.failed("正在同步壁纸，请稍后重试")
        }
        Self.inProgress.insert(indexURL)
        defer { Self.inProgress.remove(indexURL) }
        let original = try read()
        let index = try WallpaperIndex(data: original)
        if index.matches(image), verifyDesktop() {
            return
        }
        let replacement = try index.synchronized(to: image)
        guard try WallpaperIndex(data: replacement).matches(image) else {
            throw DesktopWallpaperServiceError.failed("墙纸配置校验失败，已保留原设置")
        }
        let backup = image.deletingLastPathComponent().appendingPathComponent("previous-wallpaper.plist")
        try original.write(to: backup, options: .atomic)
        try Task.checkCancellation()
        guard try read() == original else {
            throw DesktopWallpaperServiceError.failed("系统墙纸设置已变化，请重试")
        }
        try replacement.write(to: indexURL, options: .atomic)
        do {
            // Let the agent finish restarting even if the initiating view goes away.
            try await Task { @MainActor in try await reload() }.value
            try Task.checkCancellation()
            try await verify(image, verifyDesktop: verifyDesktop)
        } catch {
            try await rollback(original, image: image, replacement: replacement)
            throw error
        }
    }

    private func read() throws -> Data {
        let info = try indexURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else {
            throw DesktopWallpaperServiceError.failed("系统墙纸配置文件不可用")
        }
        return try Data(contentsOf: indexURL)
    }

    private func verify(_ image: URL, verifyDesktop: () -> Bool) async throws {
        var confirmations = 0
        for _ in 0 ..< 12 {
            try await pause()
            try Task.checkCancellation()
            if try WallpaperIndex(data: read()).matches(image), verifyDesktop() {
                confirmations += 1
                if confirmations == 3 {
                    return
                }
            } else {
                confirmations = 0
            }
        }
        throw DesktopWallpaperServiceError.failed("系统未确认所有空间及锁屏背景同步")
    }

    private func rollback(_ original: Data, image: URL, replacement: Data) async throws {
        do {
            let current = try read()
            if current == original {
                return
            }
            // Never overwrite a concurrent choice from System Settings.
            guard current == replacement || (try? WallpaperIndex(data: current).matches(image)) == true else {
                throw DesktopWallpaperServiceError.failed("系统墙纸已被其他操作更改")
            }
            try original.write(to: indexURL, options: .atomic)
            try await Task { @MainActor in try await reload() }.value
        } catch {
            JarvisLog.error(category: .window, event: "wallpaper.sync.rollback.failed", error: error)
            throw DesktopWallpaperServiceError.failed("未能确认恢复原墙纸，已保留配置备份")
        }
    }

    private static var agent: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: agentID)
            .first { $0.executableURL?.path == agentPath && !$0.isTerminated }
    }

    static func reloadAgent() async throws {
        guard let original = agent, original.processIdentifier > 0,
              kill(original.processIdentifier, SIGTERM) == 0
        else {
            throw DesktopWallpaperServiceError.failed("无法刷新当前用户的墙纸服务")
        }
        for _ in 0 ..< 40 {
            try await Task.sleep(for: .milliseconds(125))
            if let current = agent, current.processIdentifier != original.processIdentifier {
                return
            }
        }
        throw DesktopWallpaperServiceError.failed("墙纸服务未及时重新启动")
    }
}
