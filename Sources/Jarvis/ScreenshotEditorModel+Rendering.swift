import AppKit
import CoreImage

extension ScreenshotEditorModel {
    func renderCurrentCanvas() async -> Data? {
        guard let baseImage = Self.cgImage(from: originalImage) else { return nil }
        let blurred = annotations.contains { $0.kind == .mosaic && $0.mosaicStyle == .blur }
            ? Self.cgImage(from: mosaicImage(style: .blur))
            : nil
        let pixelated = annotations.contains { $0.kind == .mosaic && $0.mosaicStyle == .pixelate }
            ? Self.cgImage(from: mosaicImage(style: .pixelate))
            : nil
        let request = ScreenshotRenderRequest(
            image: baseImage,
            canvasSize: canvasSize,
            pixelScale: pixelScale,
            annotations: annotations,
            blurredImage: blurred,
            pixelatedImage: pixelated,
            translations: renderedTranslationBlocks,
            showsTranslation: translationVisible
        )
        let canvasSize = canvasSize
        let outputRect = outputRect
        return await Task.detached(priority: .userInitiated) { () -> Data? in
            guard let rendered = ScreenshotRenderPipeline().renderFullCanvas(request) else {
                return nil
            }
            guard let outputRect else {
                return Self.pngData(from: rendered, logicalSize: canvasSize)
            }
            // 只裁需要的区域：直接在渲染好的位图上切，不再把整幅编码成 PNG、解码
            // 回来、裁剪、再编码一次。6K 画布上那三步是秒级的无用功。
            guard let cropped = Self.crop(rendered, toOutputRect: outputRect, canvasSize: canvasSize) else {
                return nil
            }
            return Self.pngData(from: cropped, logicalSize: outputRect.size)
        }.value
    }

    nonisolated static func cgImage(from image: NSImage?) -> CGImage? {
        guard let image else { return nil }
        var proposedRect = NSRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil)
    }

    private nonisolated static func crop(
        _ image: CGImage,
        toOutputRect outputRect: CGRect,
        canvasSize: CGSize
    ) -> CGImage? {
        let coordinateSpace = ScreenshotCoordinateSpace(
            screenFrame: CGRect(origin: .zero, size: canvasSize),
            canvasSize: canvasSize
        )
        // CGImage 的坐标是「左上角原点、y 向下」，与画布坐标一致；输出矩形是
        // AppKit 那套 y 向上的，先用已有的换算转过去。
        let canvasRect = coordinateSpace.canvasRect(fromOutputRect: outputRect)
        let scaleX = CGFloat(image.width) / canvasSize.width
        let scaleY = CGFloat(image.height) / canvasSize.height
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let pixelRect = CGRect(
            x: canvasRect.minX * scaleX,
            y: canvasRect.minY * scaleY,
            width: canvasRect.width * scaleX,
            height: canvasRect.height * scaleY
        ).integral.intersection(bounds)
        guard !pixelRect.isEmpty else { return nil }
        return image.cropping(to: pixelRect)
    }

    /// 把渲染结果编码成 PNG，并且**写回它的逻辑尺寸**（2x 屏上就是 144dpi）。
    ///
    /// 截图原始那份 PNG 是带着这个尺寸的（`ScreenshotService.pngData` 同样设了
    /// `representation.size`：像素 600×400、点 300×200）。渲染这条路上只给像素的话，
    /// 读回来点尺寸就翻了一倍——按点数建窗口的地方会照着旧尺寸开窗，图被裁掉一半
    /// （贴图就是这样：编辑完点确认，回来的贴图只剩左下角一块）。
    private nonisolated static func pngData(from image: CGImage, logicalSize: CGSize) -> Data? {
        let representation = NSBitmapImageRep(cgImage: image)
        representation.size = logicalSize
        return representation.representation(using: .png, properties: [:])
    }

    private var pixelScale: CGFloat {
        var proposedRect = NSRect(origin: .zero, size: canvasSize)
        guard let image = originalImage.cgImage(
            forProposedRect: &proposedRect,
            context: nil,
            hints: nil
        ) else {
            return 1
        }
        return max(1, CGFloat(image.width) / max(canvasSize.width, 1))
    }

    static func makePixelatedImage(_ image: NSImage, scale: CGFloat) -> NSImage? {
        makeFilteredImage(image, filterName: "CIPixellate", value: scale)
    }

    static func makeFilteredImage(_ image: NSImage, filterName: String, value: CGFloat) -> NSImage? {
        var proposedRect = NSRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else {
            return nil
        }

        let input = CIImage(cgImage: cgImage)
        guard let filter = CIFilter(name: filterName) else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        if filterName == "CIPixellate" {
            filter.setValue(value, forKey: kCIInputScaleKey)
        } else {
            filter.setValue(value, forKey: kCIInputRadiusKey)
        }
        guard let output = filter.outputImage,
              let rendered = CIContext(options: nil).createCGImage(output.cropped(to: input.extent), from: input.extent)
        else {
            return nil
        }
        return NSImage(cgImage: rendered, size: image.size)
    }
}
