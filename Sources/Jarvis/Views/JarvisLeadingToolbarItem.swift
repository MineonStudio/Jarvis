import SwiftUI

/// Match the AI provider picker's 36pt surface and navigation placement.
/// Native toolbar backgrounds add their own leading margin; owning this
/// surface keeps buttons aligned with the app's grouped pickers.
struct JarvisLeadingToolbarItem<Content: View>: ToolbarContent {
    let id: String
    var alignment: HistoryToolbarAlignment?
    @ViewBuilder let content: Content

    var body: some ToolbarContent {
        JarvisLeadingToolbarSurface(id: id) {
            content
                .frame(height: JarvisToolbarMetrics.controlSize)
                .padding(JarvisSegmentedMetrics.padding(
                    containerHeight: JarvisToolbarMetrics.nativeSurfaceHeight,
                    itemHeight: JarvisToolbarMetrics.controlSize
                ))
                .jarvisGlass(in: Capsule(), interactive: false)
                .background {
                    if let alignment {
                        HistoryToolbarFrameProbe(alignment: alignment, edge: .leading)
                    }
                }
        }
    }
}

/// Keep the same toolbar height on modules without toolbar actions.
struct JarvisToolbarPlaceholder: ToolbarContent {
    let id: String

    var body: some ToolbarContent {
        JarvisLeadingToolbarSurface(id: id) {
            Color.clear
                .frame(width: 1, height: JarvisToolbarMetrics.nativeSurfaceHeight)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }
}

/// All module-leading toolbar content starts on the same 8pt line as the body.
/// Apply the adjustment outside the glass so the capsule's own insets stay equal.
struct JarvisLeadingToolbarSurface<Content: View>: ToolbarContent {
    let id: String
    @ViewBuilder let content: Content

    var body: some ToolbarContent {
        JarvisToolbarSurface(id: id, placement: .navigation) {
            content.padding(.leading, JarvisToolbarMetrics.leadingAdjustment)
        }
    }
}

/// Keep each action in a separate toolbar item so AppKit exposes its own label.
struct JarvisToolbarAction: ToolbarContent {
    let id: String
    let title: String
    var isEnabled = true
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(id: id, placement: .automatic) {
            JarvisToolbarTextButton(title: title, isEnabled: isEnabled, action: action)
        }
    }
}

struct JarvisToolbarTextButton: View {
    let title: String
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(JarvisToolbarButtonStyle())
            .disabled(!isEnabled)
            .opacity(isEnabled ? 1 : 0.38)
    }
}
