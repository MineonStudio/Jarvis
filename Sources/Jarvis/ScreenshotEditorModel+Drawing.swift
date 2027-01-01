import SwiftUI

extension ScreenshotEditorModel {
    func addArrow(from start: CGPoint, to end: CGPoint) {
        guard distance(from: start, to: end) > 8 else { return }
        append(.init(
            kind: .arrow,
            points: [start, end],
            text: nil,
            brushSize: arrowLineWidth,
            color: arrowColor,
            lineWidth: arrowLineWidth,
            arrowHeadSize: arrowHeadSize,
            arrowHeadStyle: arrowHeadStyle
        ))
    }

    func addRectangle(from start: CGPoint, to end: CGPoint) {
        guard distance(from: start, to: end) > 8 else { return }
        append(.init(
            kind: .rectangle,
            points: [start, end],
            text: nil,
            brushSize: rectangleLineWidth,
            color: rectangleColor,
            lineWidth: rectangleLineWidth,
            lineStyle: rectangleLineStyle
        ))
    }

    func addPen(points: [CGPoint]) {
        guard points.count > 1 else { return }
        let length = zip(points, points.dropFirst()).reduce(0.0) { total, pair in
            total + hypot(pair.1.x - pair.0.x, pair.1.y - pair.0.y)
        }
        // 和马赛克笔触同一条线：只挡「没动」。阈值给大，短笔画会变成拖了却没反应。
        guard length >= 2 else { return }
        append(.init(
            kind: .pen,
            points: points,
            text: nil,
            brushSize: penLineWidth,
            color: penColor,
            lineWidth: penLineWidth
        ))
    }

    func addMosaic(points: [CGPoint]) {
        guard points.count > 1 else { return }
        // 点一下就松手会留下宽高为 0 的马赛克：画面上看不见、也永远选不中删不掉，
        // 却让 hasVisualEdits 为真，之后每次导出都走昂贵的渲染路径。
        if mosaicMode == .rectangle {
            let rect = CGRect(
                x: min(points[0].x, points[1].x),
                y: min(points[0].y, points[1].y),
                width: abs(points[1].x - points[0].x),
                height: abs(points[1].y - points[0].y)
            )
            guard rect.width >= 4, rect.height >= 4 else { return }
        } else {
            let length = zip(points, points.dropFirst()).reduce(0.0) { total, pair in
                total + hypot(pair.1.x - pair.0.x, pair.1.y - pair.0.y)
            }
            // 只挡「没动」：渲染端对短笔画照样画出带圆头的点，阈值给大就把它
            // 变成「拖了却没反应」。
            guard length >= 2 else { return }
        }
        append(.init(
            kind: .mosaic,
            points: points,
            text: nil,
            brushSize: mosaicBrushSize,
            mosaicMode: mosaicMode,
            mosaicStyle: mosaicStyle
        ))
    }

    private func distance(from start: CGPoint, to end: CGPoint) -> CGFloat {
        hypot(end.x - start.x, end.y - start.y)
    }
}
