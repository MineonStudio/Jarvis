import AppKit
import SwiftUI

enum ScreenshotTextColor: String, CaseIterable, Identifiable, Equatable {
    case red
    case yellow
    case white
    case black
    case cyan
    case blue
    case green

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .red: "红色"
        case .yellow: "黄色"
        case .white: "白色"
        case .black: "黑色"
        case .cyan: "青色"
        case .blue: "蓝色"
        case .green: "绿色"
        }
    }

    var color: Color {
        switch self {
        case .red: Color(red: 1, green: 0.12, blue: 0.12)
        case .yellow: .yellow
        case .white: .white
        case .black: .black
        case .cyan: .cyan
        case .blue: Color(red: 0.1, green: 0.38, blue: 0.95)
        case .green: Color(red: 0.12, green: 0.62, blue: 0.25)
        }
    }
}

enum ScreenshotMosaicMode: String, CaseIterable, Identifiable, Equatable {
    case brush
    case rectangle

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .brush: "涂抹"
        case .rectangle: "框选"
        }
    }

    var icon: String {
        switch self {
        case .brush: "scribble.variable"
        case .rectangle: "rectangle.dashed"
        }
    }
}

enum ScreenshotMosaicStyle: String, CaseIterable, Identifiable, Equatable {
    case pixelate
    case blur

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .pixelate: "像素化"
        case .blur: "模糊"
        }
    }

    var icon: String {
        switch self {
        case .pixelate: "checkerboard.rectangle"
        case .blur: "drop"
        }
    }
}

enum ScreenshotArrowHeadStyle: String, CaseIterable, Identifiable, Equatable {
    case filled
    case none

    var id: String {
        rawValue
    }
}

enum ScreenshotLineStyle: String, CaseIterable, Identifiable, Equatable {
    case solid
    case dashed

    var id: String {
        rawValue
    }

    var dashPattern: [CGFloat] {
        switch self {
        case .solid: []
        case .dashed: [10, 6]
        }
    }
}

struct ScreenshotAnnotation: Identifiable, Equatable, Sendable {
    enum Kind: Equatable {
        case arrow
        case rectangle
        case pen
        case mosaic
        case text
        case comment
    }

    var id = UUID()
    let kind: Kind
    var points: [CGPoint]
    var text: String?
    var brushSize: CGFloat
    var color: ScreenshotTextColor = .red
    var lineWidth: CGFloat = 5
    var lineStyle: ScreenshotLineStyle = .solid
    var arrowHeadSize: CGFloat = 20
    var arrowHeadStyle: ScreenshotArrowHeadStyle = .filled
    var fontSize: CGFloat = 22
    var textColor: ScreenshotTextColor = .red
    var isBold = true
    var isItalic = false
    var isStrikethrough = false
    var mosaicMode: ScreenshotMosaicMode = .rectangle
    var mosaicStyle: ScreenshotMosaicStyle = .blur

    var commentNumber: Int = 0
    var commentWidth: CGFloat = 280

    /// 标注在画布坐标里的外接矩形（右键菜单的热区用）。
    var canvasBounds: CGRect {
        if kind == .comment {
            return ScreenshotCommentLayout.bounds(of: self)
        }
        let all = points.isEmpty ? [start, end] : points
        let xs = all.map(\.x)
        let ys = all.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max()
        else {
            return .zero
        }
        var box = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        if kind == .pen {
            // 横着的一笔高度是 0，右键热区会变成 1pt。把线宽算进去才能点到。
            let pad = max(lineWidth, 1) / 2
            box = box.insetBy(dx: -pad, dy: -pad)
        }
        return box
    }

    var start: CGPoint {
        points.first ?? .zero
    }

    var end: CGPoint {
        points.last ?? start
    }

    var rect: CGRect {
        let xValues = points.map(\.x)
        let yValues = points.map(\.y)
        let minX = xValues.min() ?? 0
        let minY = yValues.min() ?? 0
        let maxX = xValues.max() ?? minX
        let maxY = yValues.max() ?? minY
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// 占位尺寸（也是命中区与拖动夹取用的框）。字体与行高都取自
    /// `ScreenshotAnnotationText`——排版的字体若在这里再写一份，斜体这类要靠
    /// descriptor 拼出来的字形就会量得比实际窄。
    var textSize: CGSize {
        let lines = (text ?? "").components(separatedBy: "\n")
        let font = ScreenshotAnnotationText.font(for: self)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let lineWidths = lines.map { ($0 as NSString).size(withAttributes: attributes).width }
        let lineHeight = ScreenshotAnnotationText.lineHeight(fontSize: fontSize, font: font)
        let width = max(90, (lineWidths.max() ?? 0) + 18)
        let height = max(lineHeight + 14, lineHeight * CGFloat(max(lines.count, 1)) + 10)
        return CGSize(width: width, height: height)
    }

    var bounds: CGRect {
        switch kind {
        case .arrow:
            let padding = max(lineWidth, arrowHeadSize * 0.22) + 8
            return rect.insetBy(dx: -padding, dy: -padding)
        case .rectangle:
            return rect.insetBy(dx: -(lineWidth / 2 + 4), dy: -(lineWidth / 2 + 4))
        case .pen:
            let padding = lineWidth / 2 + 4
            return rect.insetBy(dx: -padding, dy: -padding)
        case .mosaic:
            let padding = mosaicMode == .brush ? brushSize / 2 + 4 : 4
            return rect.insetBy(dx: -padding, dy: -padding)
        case .comment:
            return ScreenshotCommentLayout.bounds(of: self)
        case .text:
            let size = textSize
            return CGRect(
                x: start.x - size.width / 2,
                y: start.y - size.height / 2,
                width: size.width,
                height: size.height
            )
        }
    }
}
