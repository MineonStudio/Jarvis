import JarvisDesignSystem
import SwiftUI

/// Plain content buttons still need a surface to cast a control-shaped shadow.
/// Outside the main content branch this preserves the original plain styling.
private struct JarvisPlainButtonSurfaceModifier: ViewModifier {
    @Environment(\.jarvisContentButtonShadows) private var showsShadow

    func body(content: Content) -> some View {
        if showsShadow {
            content
                .background(Color.jarvisPanel, in: Capsule())
                .jarvisButtonShadow()
        } else {
            content
        }
    }
}

struct JarvisContentIconSurfaceModifier: ViewModifier {
    @Environment(\.jarvisContentButtonShadows) private var showsShadow

    func body(content: Content) -> some View {
        if showsShadow {
            content.background(Color.jarvisPanel, in: Circle()).jarvisButtonShadow()
        } else {
            content
        }
    }
}

struct JarvisContentPlainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(JarvisPlainButtonSurfaceModifier())
            .opacity(configuration.isPressed ? 0.68 : 1)
    }
}

/// Settings and main-window content use flat capsules; toolbars retain glass.
private struct JarvisButtonSurfaceModifier: ViewModifier {
    let tint: Color?
    @Environment(\.jarvisFlatControls) private var usesFlatControls
    @Environment(\.jarvisContentButtonShadows) private var showsShadow

    func body(content: Content) -> some View {
        if usesFlatControls {
            content
                .background(tint ?? (showsShadow ? Color.jarvisPanel : SettingsSurface.controlFill), in: Capsule())
                .contentShape(Capsule())
                .jarvisButtonShadow()
        } else {
            content
                .jarvisGlass(tint: tint, cornerRadius: JarvisMetrics.controlRadius)
                .contentShape(RoundedRectangle(cornerRadius: JarvisMetrics.controlRadius, style: .continuous))
        }
    }
}

struct JarvisPrimaryButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(JarvisTypography.controlEmphasis)
            .foregroundStyle(isEnabled ? Color.white : Color.secondary)
            .padding(.horizontal, JarvisSpacing.buttonHorizontalInset)
            .padding(.vertical, JarvisSpacing.buttonVerticalInset)
            .opacity(configuration.isPressed ? 0.78 : (isEnabled ? 1 : 0.78))
            .modifier(JarvisButtonSurfaceModifier(
                tint: isEnabled ? Color.jarvisAccent : Color.primary.opacity(0.12)
            ))
            .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.98 : 1))
            .animation(
                JarvisMotion.animation(JarvisMotion.buttonPress, reduceMotion: reduceMotion),
                value: configuration.isPressed
            )
    }
}

/// Text-first action style for module operation bars. The operation bar owns
/// placement and spacing; individual actions provide only their label and
/// hover/press feedback, so no control can grow into a toolbar background.
/// Controls that intentionally draw their own surface must be wrapped in
/// `JarvisToolbarSurface` at the ToolbarItem boundary.
struct JarvisToolbarButtonStyle: ButtonStyle {
    var hoverScale: CGFloat = 1.03
    var animatesPress = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Menu labels must keep a stable frame. Hovering popup items toggles
    /// press/hover on macOS and would otherwise flicker the attached list.
    static func menu() -> Self {
        Self(hoverScale: 1, animatesPress: false)
    }

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = animatesPress && configuration.isPressed
        configuration.label
            .font(JarvisTypography.control)
            .foregroundStyle(Color.primary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 10)
            .frame(height: JarvisToolbarMetrics.controlSize)
            .opacity(isPressed ? 0.68 : 1)
            .contentShape(Capsule())
            .modifier(JarvisPlainButtonSurfaceModifier())
            .jarvisHoverFeedback(in: Capsule(), scale: hoverScale)
            .scaleEffect(reduceMotion || !isPressed ? 1 : 0.98)
            .animation(
                JarvisMotion.animation(JarvisMotion.buttonPress, reduceMotion: reduceMotion),
                value: isPressed
            )
    }
}

/// Shared zoom pair used by the clipboard, screenshot, and resume toolbars.
///
/// The native toolbar item surface sets the height, so the row fills its host
/// instead of forcing a custom frame; a custom 32-point capsule was shorter
/// than adjacent toolbar controls.
struct JarvisToolbarZoomControl: View {
    let canZoomOut: Bool
    let canZoomIn: Bool
    let zoomOutLabel: String
    let zoomInLabel: String
    let onZoomOut: () -> Void
    let onZoomIn: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            zoomButton(
                systemName: "minus",
                help: zoomOutLabel,
                isEnabled: canZoomOut,
                action: onZoomOut
            )

            Divider()
                .frame(height: 16)
                .opacity(0.35)

            zoomButton(
                systemName: "plus",
                help: zoomInLabel,
                isEnabled: canZoomIn,
                action: onZoomIn
            )
        }
        .padding(.horizontal, 2)
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }

    private func zoomButton(
        systemName: String,
        help: String,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            withAnimation(
                JarvisMotion.animation(JarvisMotion.content, reduceMotion: reduceMotion)
            ) {
                action()
            }
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(JarvisPressButtonStyle(pressedScale: 0.92, pressedOpacity: 0.75))
        .opacity(isEnabled ? 1 : 0.35)
        .disabled(!isEnabled)
        .accessibilityLabel(help)
    }
}

struct JarvisSecondaryButtonStyle: ButtonStyle {
    let tint: Color?

    init(tint: Color? = nil) {
        self.tint = tint
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(JarvisTypography.control)
            .foregroundStyle(tint ?? .primary)
            .padding(.horizontal, JarvisSpacing.buttonHorizontalInset)
            .padding(.vertical, JarvisSpacing.buttonVerticalInset)
            .opacity(configuration.isPressed ? 0.68 : 1)
            .modifier(JarvisButtonSurfaceModifier(tint: nil))
            .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.98 : 1))
            .animation(
                JarvisMotion.animation(JarvisMotion.buttonPress, reduceMotion: reduceMotion),
                value: configuration.isPressed
            )
    }
}
