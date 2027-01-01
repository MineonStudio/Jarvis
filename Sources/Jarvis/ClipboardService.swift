import AppKit
import AVFoundation
import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// The timer and pasteboard state are main-thread owned; worker closures only
/// use the thread-safe cache store and immutable snapshots captured below.
final class ClipboardService: @unchecked Sendable {
    private let cacheStore: ClipboardCacheStore
    private var timer: Timer?
    private var lastChangeCount = NSPasteboard.general.changeCount
    private var onChange: (@MainActor @Sendable (ClipboardItem) -> Void)?
    private var prepareCacheSpace: (@Sendable (Int64) -> Bool)?

    init(cacheStore: ClipboardCacheStore = ClipboardCacheStore()) {
        self.cacheStore = cacheStore
    }

    func start(
        onChange: @escaping @MainActor @Sendable (ClipboardItem) -> Void,
        prepareCacheSpace: @escaping @Sendable (Int64) -> Bool = { _ in true }
    ) {
        self.onChange = onChange
        self.prepareCacheSpace = prepareCacheSpace
        timer?.invalidate()
        JarvisLog.info(
            category: .clipboard,
            event: "service.start",
            fields: ["pollIntervalMilliseconds": "550"]
        )
        let timer = Timer(timeInterval: 0.55, repeats: true) { [weak self] _ in
            self?.checkPasteboard()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        onChange = nil
        prepareCacheSpace = nil
        lastChangeCount = NSPasteboard.general.changeCount
        JarvisLog.info(category: .clipboard, event: "service.stop")
    }

    func markCurrentPasteboardAsHandled() {
        lastChangeCount = NSPasteboard.general.changeCount
        JarvisLog.debug(
            category: .clipboard,
            event: "pasteboard.markHandled"
        )
    }

    deinit {
        timer?.invalidate()
        JarvisLog.info(
            category: .clipboard,
            event: "service.stop"
        )
    }

    private func checkPasteboard() {
        let pasteboard = NSPasteboard.general
        let changeCount = pasteboard.changeCount
        guard changeCount != lastChangeCount else { return }
        if ClipboardPasteboardPrivacy.shouldIgnore(pasteboard) {
            lastChangeCount = changeCount
            JarvisLog.debug(
                category: .clipboard,
                event: "capture.ignored",
                result: "privacyMarker"
            )
            return
        }
        let capturedAt = Date()
        // #18：主线程只取 changeCount。string/data(forType:) 是大内存拷贝，
        // 550ms 轮询挂在主运行循环上，复制大截图会掉帧——数据读取放后台。
        // 这里先同步记下 changeCount，避免两次 tick 重复处理同一份内容。
        lastChangeCount = changeCount
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let pasteboard = NSPasteboard.general
            let fileURLs = Self.fileURLs(from: pasteboard)
            let text = pasteboard.string(forType: .string)
            let pngData = pasteboard.data(forType: .png)
            let tiffData = pngData == nil ? pasteboard.data(forType: .tiff) : nil
            // 读取期间又有新复制：丢弃这次结果。新内容会触发下一次 tick
            // （changeCount 已变），由新的读取处理，避免重复入库。
            guard pasteboard.changeCount == changeCount else { return }
            Task { @MainActor [weak self] in
                self?.handleCapturedContent(
                    fileURLs: fileURLs,
                    text: text,
                    pngData: pngData,
                    tiffData: tiffData,
                    capturedAt: capturedAt
                )
            }
        }
    }

    /// #18 的下半段：处理后台读回来的剪贴板内容，跑在主线程。
    /// 参数都是不可变快照；self 的 var 不在后台块里读，沿用 M-G 的约定。
    private func handleCapturedContent(
        fileURLs: [URL],
        text: String?,
        pngData: Data?,
        tiffData: Data?,
        capturedAt: Date
    ) {
        if !fileURLs.isEmpty {
            JarvisLog.notice(
                category: .clipboard,
                event: "capture.detected",
                fields: [
                    "kind": "file",
                    "itemCount": String(fileURLs.count)
                ]
            )
            for (index, url) in fileURLs.enumerated() {
                captureFile(url, createdAt: capturedAt.addingTimeInterval(Double(index) * 0.000001))
            }
            return
        }

        if let text, !text.isEmpty {
            captureText(text, capturedAt: capturedAt)
            return
        }

        if let pngData {
            JarvisLog.notice(
                category: .clipboard,
                event: "capture.detected",
                fields: [
                    "kind": "image",
                    "bytes": String(pngData.count)
                ]
            )
            captureImage(pngData, createdAt: capturedAt)
            return
        }
        if let tiffData {
            JarvisLog.notice(
                category: .clipboard,
                event: "capture.detected",
                fields: [
                    "kind": "image",
                    "sourceFormat": "tiff",
                    "bytes": String(tiffData.count)
                ]
            )
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let imageData = Self.pngData(fromTIFF: tiffData) else {
                    JarvisLog.error(
                        category: .clipboard,
                        event: "capture.convert.failed",
                        fields: ["sourceFormat": "tiff"]
                    )
                    return
                }
                Task { @MainActor [weak self] in
                    self?.captureImage(imageData, createdAt: capturedAt)
                }
            }
        }
    }

    private func captureText(_ text: String, capturedAt: Date) {
        JarvisLog.notice(
            category: .clipboard,
            event: "capture.detected",
            fields: [
                "kind": "text",
                "bytes": String(text.utf8.count)
            ]
        )
        let callback = onChange
        let cacheStore = self.cacheStore
        let prepareCacheSpace = self.prepareCacheSpace
        DispatchQueue.global(qos: .utility).async {
            let data = Data(text.utf8)
            guard prepareCacheSpace?(Int64(data.count)) != false else { return }
            let path = cacheStore.storeData(data, fileExtension: "txt")
            // M-H：超阈值文本不内联进历史 JSON，全文只走 textPath 文件；
            // 卡片预览与搜索用截断片段，复制/拖拽走 resolvedText 读文件。
            let inlineText: String? = Int64(data.count) <= ClipboardLimits.maximumInlineTextSize ? text : nil
            let item = ClipboardItem(
                createdAt: capturedAt,
                kind: .text,
                text: inlineText,
                textSnippet: inlineText == nil ? String(text.prefix(ClipboardItem.textSnippetPrefixLength)) : nil,
                textPath: path,
                fileSize: Int64(data.count),
                fingerprintValue: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
                isStoredCopy: path != nil
            )
            JarvisLog.info(
                category: .clipboard,
                event: "capture.complete",
                result: path == nil ? "inlineOnly" : (inlineText == nil ? "fileOnly" : "stored"),
                fields: [
                    "kind": "text",
                    "bytes": String(data.count),
                    "storedCopy": String(path != nil)
                ]
            )
            Task { @MainActor in
                callback?(item)
            }
        }
    }

    static func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
        pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        )?.compactMap { $0 as? URL }
            .filter(\.isFileURL) ?? []
    }

    private static func pngData(fromTIFF tiffData: Data) -> Data? {
        guard let bitmap = NSBitmapImageRep(data: tiffData) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }
}

extension ClipboardService {
    private func captureFile(_ url: URL, createdAt: Date) {
        let callback = onChange
        let cacheStore = self.cacheStore
        let prepareCacheSpace = self.prepareCacheSpace
        DispatchQueue.global(qos: .utility).async {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey, .contentModificationDateKey])
            else {
                JarvisLog.error(
                    category: .clipboard,
                    event: "capture.fileMetadata.failed",
                    fields: ["kind": "file"]
                )
                return
            }

            let fileSize = Int64(values.fileSize ?? 0)
            let contentType = values.contentType
            let modificationTimestamp = values.contentModificationDate?.timeIntervalSince1970 ?? 0
            let kind = Self.kind(for: url, contentType: contentType)
            let storedPath: String?
            if fileSize <= ClipboardLimits.maximumStoredFileSize {
                guard prepareCacheSpace?(fileSize) != false else { return }
                storedPath = cacheStore.storeFile(url, fileSize: fileSize)
            } else {
                storedPath = nil
            }
            let path = storedPath ?? url.path
            let finishCapture: @Sendable (String?) -> Void = { thumbnailPath in
                let fingerprint = "\(url.path)|\(fileSize)|\(modificationTimestamp)"
                let item = ClipboardItem(
                    createdAt: createdAt,
                    kind: kind,
                    filePath: path,
                    thumbnailPath: thumbnailPath,
                    fileName: url.lastPathComponent,
                    fileSize: fileSize,
                    fileUTI: contentType?.identifier,
                    fingerprintValue: fingerprint,
                    isStoredCopy: storedPath != nil
                )
                JarvisLog.info(
                    category: .clipboard,
                    event: "capture.complete",
                    result: storedPath == nil ? "sourceReference" : "stored",
                    fields: [
                        "kind": kind.rawValue,
                        "bytes": String(fileSize),
                        "storedCopy": String(storedPath != nil),
                        "thumbnailStored": String(thumbnailPath != nil)
                    ]
                )
                Task { @MainActor in
                    callback?(item)
                }
            }

            guard kind == .video else {
                finishCapture(nil)
                return
            }

            // 复用函数入口在主线程捕获的 cacheStore/prepareCacheSpace：
            // 后台块里重读 self 的 var 会与 MainActor 上 stop() 的写入竞态（M-G）。
            ClipboardVideoThumbnailGenerator.makeCGImageAsync(for: URL(fileURLWithPath: path)) { image in
                guard let image,
                      let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                else {
                    JarvisLog.debug(
                        category: .clipboard,
                        event: "capture.videoThumbnail.unavailable"
                    )
                    finishCapture(nil)
                    return
                }
                DispatchQueue.global(qos: .utility).async {
                    guard prepareCacheSpace?(Int64(data.count)) != false else {
                        finishCapture(nil)
                        return
                    }
                    finishCapture(cacheStore.storeData(data, fileExtension: "png"))
                }
            }
        }
    }

    private func captureImage(_ data: Data, createdAt: Date) {
        let callback = onChange
        let cacheStore = self.cacheStore
        let prepareCacheSpace = self.prepareCacheSpace
        DispatchQueue.global(qos: .utility).async {
            guard prepareCacheSpace?(Int64(data.count)) != false else { return }
            let path = cacheStore.storeData(data, fileExtension: "png")
            let item = ClipboardItem(
                createdAt: createdAt,
                kind: .image,
                imagePath: path,
                // 图片项不留名字：拖出去时按「复制时间」现取（`ClipboardSharing`）。
                // 存一个固定的 `图片.png` 只会让每次拖拽都撞名。
                fileName: nil,
                fileSize: Int64(data.count),
                fileUTI: UTType.png.identifier,
                fingerprintValue: ImageContentHash.sha256(data),
                isStoredCopy: path != nil
            )
            JarvisLog.info(
                category: .clipboard,
                event: "capture.complete",
                result: path == nil ? "unavailable" : "stored",
                fields: [
                    "kind": "image",
                    "bytes": String(data.count),
                    "storedCopy": String(path != nil)
                ]
            )
            Task { @MainActor in
                callback?(item)
            }
        }
    }

    private static func kind(for url: URL, contentType: UTType?) -> ClipboardKind {
        if contentType?.conforms(to: .movie) == true {
            return .video
        }
        let videoExtensions = Set(["mp4", "mov", "m4v", "avi", "mkv", "webm", "wmv", "flv"])
        return videoExtensions.contains(url.pathExtension.lowercased()) ? .video : .file
    }
}

final class ClipboardStore: @unchecked Sendable {
    private let file: JarvisJSONFile<[ClipboardItem]>

    init() {
        file = JarvisJSONFile(
            directoryURL: JarvisAppDirectory.url(),
            fileName: "clipboard-history.json",
            logDomain: "history",
            logCategory: .clipboard
        )
    }

    init(directoryURL: URL) {
        file = JarvisJSONFile(
            directoryURL: directoryURL,
            fileName: "clipboard-history.json",
            logDomain: "history",
            logCategory: .clipboard
        )
    }

    func load() -> [ClipboardItem] {
        ClipboardOrdering.newestFirst(file.readOrDefault([]))
    }

    /// - Parameter revision: 调用方读取待写入状态时分配的版本号。早于已落盘版本的
    ///   写入会被丢弃，`nil` 表示无条件写入。
    @discardableResult
    func save(_ items: [ClipboardItem], revision: UInt64? = nil) -> Bool {
        file.write(items, revision: revision)
    }
}
