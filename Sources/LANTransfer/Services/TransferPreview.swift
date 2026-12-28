import AVFoundation
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers

enum TransferPreviewKind: Equatable {
    case image, video, audio, pdf, text, document

    init?(name: String) {
        let ext = (name as NSString).pathExtension.lowercased()
        guard let type = UTType(filenameExtension: ext) else { return nil }
        if type.conforms(to: .image) {
            self = .image
        } else if type.conforms(to: .movie) || type.conforms(to: .video) {
            self = .video
        } else if type.conforms(to: .audio) {
            self = .audio
        } else if type.conforms(to: .pdf) {
            self = .pdf
        } else if ["doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "rtf"].contains(ext) {
            self = .document
        } else if type.conforms(to: .text) || type.conforms(to: .json) || ["md", "log"].contains(ext) {
            self = .text
        } else {
            return nil
        }
    }
}

extension Transfer {
    var previewKind: TransferPreviewKind? {
        isText ? nil : TransferPreviewKind(name: name)
    }

    /// URL resource values may be cached even after a file is replaced at the same path.
    var availableFile: URL? {
        guard !isText, let url = resourceURL, url.isFileURL,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.size] as? NSNumber)?.int64Value == total,
              FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        return url
    }

    var previewURL: URL? {
        guard status == .completed, previewKind != nil else { return nil }
        return availableFile
    }
}

enum TransferPreview {
    case picture(CGImage)
    case excerpt(String)
    case audio(String)

    static func load(_ url: URL, kind: TransferPreviewKind) async -> TransferPreview? {
        switch kind {
        case .text:
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: 4096), !data.isEmpty, !data.contains(0) else { return nil }
            // The byte limit may split the last UTF-8 scalar.
            for trim in 0 ... min(3, data.count - 1) {
                if let text = String(bytes: data.dropLast(trim), encoding: .utf8) {
                    return .excerpt(String(text.prefix(320)))
                }
            }
            return nil
        case .audio:
            let asset = AVURLAsset(url: url)
            guard let duration = try? await asset.load(.duration), duration.seconds.isFinite, duration.seconds >= 0 else { return nil }
            let seconds = Int(min(duration.seconds, 1e9))
            return .audio(String(format: "%d:%02d", seconds / 60, seconds % 60))
        default:
            guard let image = await thumbnail(url, kind: kind) else { return nil }
            return .picture(image)
        }
    }

    private static let dimension: CGFloat = 512

    static func thumbnail(_ url: URL, kind: TransferPreviewKind) async -> CGImage? {
        switch kind {
        case .image:
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let type = CGImageSourceGetType(source), UTType(type as String)?.conforms(to: .image) == true else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: dimension
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        case .pdf:
            return pdfCover(url)
        case .video:
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: dimension, height: dimension)
            return try? await generator.image(at: .zero).image
        case .document:
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: dimension, height: dimension), scale: 1, representationTypes: .thumbnail)
            return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
        case .text, .audio:
            return nil
        }
    }

    private static func pdfCover(_ url: URL) -> CGImage? {
        guard let document = CGPDFDocument(url as CFURL), let page = document.page(at: 1) else { return nil }
        var size = page.getBoxRect(.cropBox).size
        if page.rotationAngle % 180 != 0 {
            size = CGSize(width: size.height, height: size.width)
        }
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        let longest = max(size.width, size.height)
        let width = max(1, Int(size.width / longest * dimension))
        let height = max(1, Int(size.height / longest * dimension))
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(rect)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        return context.makeImage()
    }
}

extension TransferPreview {
    /// Never decode media on the HTTP connection queue, and never count a thumbnail as a download.
    static func render(_ task: Transfer, on queue: DispatchQueue, completion: @escaping @Sendable (Data?) -> Void) {
        Task.detached(priority: .utility) {
            let data = await thumbnailPNG(task)
            queue.async { completion(data) }
        }
    }

    private static func thumbnailPNG(_ task: Transfer) async -> Data? {
        guard let url = task.previewURL, let kind = task.previewKind, kind != .document,
              let image = await thumbnail(url, kind: kind), task.previewURL == url else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
