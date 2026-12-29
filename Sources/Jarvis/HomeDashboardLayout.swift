import Foundation

/// Keep all dashboard content visible. Very small windows use a proportionally
/// scaled canvas rather than hiding panels or adding a page scroll view.
/// Monitoring cards use content-sized heights, independent of window height.
/// Keep the greeting and calendar within a comfortable range on large displays.
struct HomeDashboardLayout {
    let scale: CGFloat
    let canvas: CGSize

    static let topPadding: CGFloat = 16
    static let bottomPadding: CGFloat = 16
    static let horizontalPadding: CGFloat = 16
    static let rowSpacing: CGFloat = 12
    static let bandSpacing: CGFloat = rowSpacing * 2
    /// 28pt insets + 16pt title + 10pt gap + 48pt readings, rounded up.
    static let metricsHeight: CGFloat = 104
    /// Only a visible thermal advisory needs another gap and two text lines.
    static let metricsGuidanceHeight: CGFloat = 136
    /// A date cell is about 39pt. Taller week rows only open empty gaps.
    static let calendarPreferredRowHeight: CGFloat = 52

    init(size: CGSize) {
        scale = max(0.01, min(1, size.width / 900, size.height / 620))
        canvas = CGSize(width: max(0, size.width) / scale, height: max(0, size.height) / scale)
    }

    static func bands(contentHeight: CGFloat, showsThermalGuidance: Bool = false) -> HomeDashboardBands {
        let metrics = showsThermalGuidance ? metricsGuidanceHeight : metricsHeight
        let extra = max(0, contentHeight - 588)
        let headerHeight = min(248, 100 + extra * 0.46)
        let overview = max(0, contentHeight - headerHeight - metrics - bandSpacing)
        return HomeDashboardBands(header: headerHeight, metrics: metrics, overview: overview)
    }

    /// November 2026 spans six Monday-first weeks, December spans five.
    /// Keep controls and date positions independent of the displayed month.
    static let calendarWeeks = 6

    static func calendarRowHeight(availableHeight: CGFloat) -> CGFloat {
        min(calendarPreferredRowHeight, max(1, availableHeight / CGFloat(calendarWeeks)))
    }
}

struct HomeDashboardBands: Equatable {
    let header: CGFloat
    let metrics: CGFloat
    let overview: CGFloat
}
