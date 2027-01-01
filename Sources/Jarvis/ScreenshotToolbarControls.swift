import SwiftUI
import Translation

/// 自绘的马赛克图标，按统一墨迹尺寸等比缩放（原来写死 24pt，比同排符号大一截）。
struct MosaicToolIcon: View {
    let color: Color
    var size: CGFloat = ScreenshotToolbarIconMetrics.targetInkHeight

    var body: some View {
        let gap = size * 0.083
        let stroke = size * 0.0625
        let square = (size - gap - stroke) / 2

        ZStack {
            VStack(spacing: gap) {
                ForEach(0 ..< 2, id: \.self) { row in
                    HStack(spacing: gap) {
                        ForEach(0 ..< 2, id: \.self) { column in
                            Rectangle()
                                .fill((row + column).isMultiple(of: 2) ? color : .clear)
                                .frame(width: square, height: square)
                        }
                    }
                }
            }

            // 用 strokeBorder 而不是 stroke：描边居中的话有一半会落到画框外，
            // 墨迹就比同排符号高一截。
            RoundedRectangle(cornerRadius: size * 0.083, style: .continuous)
                .strokeBorder(color, lineWidth: stroke)
        }
        .frame(width: size, height: size)
    }
}

/// 沿用吸管符号的斜向：右上为容器，左下为吸口，并对齐同排墨迹高度。
struct ScreenshotEyedropperIcon: View {
    var body: some View {
        Image(systemName: "eyedropper")
            .font(.system(size: ScreenshotToolbarIconMetrics.symbolPointSize, weight: .medium))
            .scaleEffect(0.9)
    }
}

/// 二级行里的可选项，与录屏范围按钮共用中性色胶囊选中态。
struct ScreenshotToolbarOptionButton: View {
    var icon: String?
    var title: String?
    let selected: Bool
    let help: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .medium))
                }
                if let title {
                    Text(title)
                        .font(selected ? JarvisTypography.controlEmphasis : JarvisTypography.control)
                }
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, title == nil ? 0 : 9)
            .frame(width: title == nil ? 28 : nil, height: ScreenshotToolbarMetrics.secondaryControlHeight)
            .captureToolbarSelection(isSelected: selected, isHovered: isHovered)
            .contentShape(Capsule())
        }
        .buttonStyle(JarvisPressButtonStyle(pressedScale: 0.97, pressedOpacity: 0.84))
        .help(help)
        .accessibilityLabel(title ?? help)
        .animation(
            JarvisMotion.animation(JarvisMotion.hover, reduceMotion: reduceMotion),
            value: isHovered
        )
        .animation(
            JarvisMotion.animation(JarvisMotion.selection, reduceMotion: reduceMotion),
            value: selected
        )
        .onHover { isHovering in
            withAnimation(
                JarvisMotion.animation(JarvisMotion.hover, reduceMotion: reduceMotion)
            ) {
                isHovered = isHovering
            }
        }
    }
}

/// 目标语言。箭头跟在文字右边，菜单从这颗胶囊的屏幕位置展开。
///
/// 不用 SwiftUI `Menu`：它在截图这层无边框面板里会把箭头拽到文字左边，弹出层也
/// 对不齐这颗按钮。
struct TranslationLanguageChip: View {
    let title: String
    let selected: ScreenshotTranslationLanguage
    let onSelect: (ScreenshotTranslationLanguage) -> Void

    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(JarvisTypography.control)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 9)
            .frame(height: ScreenshotToolbarMetrics.secondaryControlHeight)
            .background(Color.primary.opacity(0.06), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(JarvisPressButtonStyle(pressedScale: 0.97, pressedOpacity: 0.84))
        .accessibilityLabel("目标语言")
        .accessibilityValue(title)
        .background {
            TranslationLanguageMenuAnchor(
                isPresented: $isPresented,
                selected: selected,
                onSelect: onSelect
            )
        }
    }
}

/// 把语言列表贴在胶囊上。截图窗口盖住全屏，弹层必须是它的子窗口，否则会落到画面后面
/// 或相对错误的坐标系弹出。选项样式跟主窗口工具栏的下拉菜单是同一套。
private struct TranslationLanguageMenuAnchor: NSViewRepresentable {
    @Binding var isPresented: Bool
    let selected: ScreenshotTranslationLanguage
    let onSelect: (ScreenshotTranslationLanguage) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.anchorView = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.update(
            anchorView: nsView,
            isPresented: isPresented,
            selected: selected,
            onSelect: onSelect,
            dismiss: { isPresented = false }
        )
    }

    static func dismantleNSView(_: NSView, coordinator: Coordinator) {
        coordinator.dismiss()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    @MainActor
    final class Coordinator {
        weak var anchorView: NSView?
        private var panel: NSPanel?
        private var outsideClickMonitor: Any?
        private var dismissAction: (() -> Void)?

        func update(
            anchorView: NSView,
            isPresented: Bool,
            selected: ScreenshotTranslationLanguage,
            onSelect: @escaping (ScreenshotTranslationLanguage) -> Void,
            dismiss: @escaping () -> Void
        ) {
            self.anchorView = anchorView
            dismissAction = dismiss
            guard isPresented, anchorView.bounds.width > 1, anchorView.bounds.height > 1 else {
                self.dismiss()
                return
            }
            if panel == nil {
                present(selected: selected, onSelect: onSelect)
            } else {
                positionPanel()
            }
        }

        func dismiss() {
            if let outsideClickMonitor {
                NSEvent.removeMonitor(outsideClickMonitor)
                self.outsideClickMonitor = nil
            }
            guard let panel else { return }
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            panel.close()
            self.panel = nil
        }

        private func present(
            selected: ScreenshotTranslationLanguage,
            onSelect: @escaping (ScreenshotTranslationLanguage) -> Void
        ) {
            guard let anchorView, let parentWindow = anchorView.window else { return }

            let panel = TranslationLanguageMenuPanel(
                contentRect: .zero,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            let options = ScreenshotTranslationLanguage.allCases.map { language in
                JarvisDropdownOption(id: language.rawValue, title: language.title)
            }
            let menu = JarvisDropdownPillMenuList(
                options: options,
                selectionID: selected.rawValue,
                showsSelectedOption: true,
                controlWidth: JarvisDropdownMetrics.menuWidth(
                    for: selected.title,
                    options: options
                ),
                onSelect: { [weak self] optionID in
                    guard let language = ScreenshotTranslationLanguage(rawValue: optionID) else { return }
                    self?.dismiss()
                    self?.dismissAction?()
                    onSelect(language)
                }
            )
            let hostingView = NSHostingView(rootView: menu.jarvisAccentAware())
            let fittingSize = hostingView.fittingSize
            hostingView.frame = NSRect(origin: .zero, size: fittingSize)
            panel.setContentSize(fittingSize)
            CaptureToolbarAppearance.shared.register(panel)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.isFloatingPanel = true
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.becomesKeyOnlyIfNeeded = false
            panel.ignoresMouseEvents = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            panel.contentView = hostingView

            self.panel = panel
            parentWindow.addChildWindow(panel, ordered: .above)
            positionPanel()
            panel.makeKeyAndOrderFront(nil)
            installOutsideClickMonitor()
        }

        private func positionPanel() {
            guard let panel, let anchorView, let parentWindow = anchorView.window else { return }
            let anchorRect = parentWindow.convertToScreen(anchorView.convert(anchorView.bounds, to: nil))
            let visibleFrame = parentWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
            let panelSize = panel.frame.size
            let gap = JarvisDropdownMetrics.triggerGap
            let below = anchorRect.minY - gap - panelSize.height
            let originY = below >= visibleFrame.minY
                ? below
                : min(anchorRect.maxY + gap, visibleFrame.maxY - panelSize.height)
            let originX = JarvisDropdownMetrics.menuOriginX(
                anchorMinX: anchorRect.minX,
                panelWidth: panelSize.width,
                visibleFrame: visibleFrame
            )
            panel.setFrameOrigin(NSPoint(x: originX, y: originY))
        }

        private func installOutsideClickMonitor() {
            outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
                guard let self, let panel = self.panel else { return event }
                if event.window === panel {
                    return event
                }
                let closesFromAnchor = self.isAnchorClick(event)
                self.dismiss()
                self.dismissAction?()
                return closesFromAnchor ? nil : event
            }
        }

        private func isAnchorClick(_ event: NSEvent) -> Bool {
            guard
                let eventWindow = event.window,
                let anchorView,
                let anchorWindow = anchorView.window
            else {
                return false
            }
            let point = eventWindow.convertToScreen(
                NSRect(origin: event.locationInWindow, size: .zero)
            ).origin
            let anchorRect = anchorWindow.convertToScreen(anchorView.convert(anchorView.bounds, to: nil))
            return anchorRect.contains(point)
        }
    }
}

/// 截图浮层在 `.screenSaver`，普通弹层会落到画面后面。这层面板盖在工具栏上，
/// 并且能成为 key window，悬浮跟踪才跟主窗口下拉菜单一样生效。
private final class TranslationLanguageMenuPanel: NSPanel {
    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        false
    }
}

/// 箭头、框选、画笔的五档线宽。每一档是一个固定粗细，档位本身用越来越粗的笔触表示。
struct ScreenshotStrokeStagePicker: View {
    @Binding var width: CGFloat

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(ScreenshotStrokeWidth.stages.enumerated()), id: \.offset) { index, stage in
                ScreenshotStrokeStageButton(
                    markHeight: Self.markHeight(at: index),
                    stage: stage,
                    selected: width == stage
                ) {
                    width = stage
                }
            }
        }
    }

    /// 按钮里的笔触高度。和真实线宽同一方向变粗，但收进 26pt 高的控件里。
    private static func markHeight(at index: Int) -> CGFloat {
        let heights: [CGFloat] = [2, 3.5, 5, 7, 10]
        guard heights.indices.contains(index) else { return heights.last ?? 2 }
        return heights[index]
    }
}

struct ScreenshotStrokeStageButton: View {
    let markHeight: CGFloat
    let stage: CGFloat
    let selected: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Capsule()
                .fill(Color.primary)
                .frame(width: 14, height: markHeight)
                .frame(width: 28, height: ScreenshotToolbarMetrics.secondaryControlHeight)
                .captureToolbarSelection(isSelected: selected, isHovered: isHovered)
                .contentShape(Capsule())
        }
        .buttonStyle(JarvisPressButtonStyle(pressedScale: 0.97, pressedOpacity: 0.84))
        .accessibilityLabel("粗细 \(Int(stage))")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .animation(
            JarvisMotion.animation(JarvisMotion.hover, reduceMotion: reduceMotion),
            value: isHovered
        )
        .animation(
            JarvisMotion.animation(JarvisMotion.selection, reduceMotion: reduceMotion),
            value: selected
        )
        .onHover { isHovering in
            withAnimation(
                JarvisMotion.animation(JarvisMotion.hover, reduceMotion: reduceMotion)
            ) {
                isHovered = isHovering
            }
        }
    }
}

/// 二级行里的文字按钮：与下拉芯片同一种胶囊外形。
struct SecondaryCapsuleButton: View {
    let title: String
    var isProminent = false
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(isProminent ? JarvisTypography.controlEmphasis : JarvisTypography.control)
                .foregroundStyle(
                    isEnabled
                        ? (isProminent ? Color.white : Color.primary)
                        : Color.secondary.opacity(0.5)
                )
                .padding(.horizontal, 11)
                .frame(height: ScreenshotToolbarMetrics.secondaryControlHeight)
                .background(
                    isProminent && isEnabled
                        ? AnyShapeStyle(JarvisMotion.selectionPillTint)
                        : AnyShapeStyle(Color.primary.opacity(0.06)),
                    in: Capsule()
                )
                .contentShape(Capsule())
        }
        .buttonStyle(JarvisPressButtonStyle(pressedScale: 0.97, pressedOpacity: 0.84))
        .disabled(!isEnabled)
    }
}
