import SwiftUI
import Translation

// MARK: - Screenshot editing toolbar

/// 分隔线的统一口径：一级行和二级行原来各写一个透明度（0.22 / 0.16）。
enum ScreenshotToolbarDivider {
    static let color = Color.primary.opacity(0.18)
}

struct ScreenshotToolbar: View {
    @ObservedObject var editor: ScreenshotEditorModel
    @ObservedObject var layout: ScreenshotToolbarLayoutModel
    let onAction: (ScreenshotAction) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 悬停中的一级工具 / 翻译按钮 / 行内动作按钮：同一时刻只会悬停在其中之一，
    /// 一排按钮共用一组状态就够了。
    @State private var hoveredTool: ScreenshotTool?
    @State private var isHoveringTranslation = false
    @State private var hoveredAction: String?
}

extension ScreenshotToolbar {
    var body: some View {
        GlassEffectContainer(spacing: ScreenshotToolbarMetrics.pillSpacing) {
            VStack(spacing: ScreenshotToolbarMetrics.pillSpacing) {
                if layout.placesSecondaryRowAboveMain {
                    // 工具栏在选区上方：主行贴着选区（窗口下沿），二级行向上伸展。
                    // 否则收起二级行时窗口一变矮，主行会跟着弹一下。
                    secondaryRow
                    mainRow
                } else {
                    mainRow
                    secondaryRow
                }
            }
        }
        // 不额外留边：胶囊就是窗口本身，留白会变成同样的死区，也会让工具栏放到
        // 选区上方时的间距比放下方时多出一截。
        .frame(
            width: layout.width,
            height: editor.secondaryBarVisible
                ? ScreenshotToolbarMetrics.expandedHeight
                : ScreenshotToolbarMetrics.compactHeight
        )
        .translationTask(editor.appleTranslationConfiguration) { @Sendable session in
            await editor.consumeAppleTranslationSession(session)
        }
        .jarvisAccentAware()
    }

    /// 主按钮行：撑满窗口宽度（面板按固定宽度摆位，胶囊收窄就会留下看得见截图、
    /// 点下去却没反应的死区）。
    private var mainRow: some View {
        mainToolRow
            .frame(height: ScreenshotToolbarMetrics.mainRowHeight)
            .padding(.horizontal, ScreenshotToolbarMetrics.mainRowHorizontalPadding)
            .frame(maxWidth: .infinity)
            .captureToolbarGlassSurface()
    }

    /// 二级行：按内容自适应，居中显示。
    @ViewBuilder
    private var secondaryRow: some View {
        if editor.secondaryBarVisible {
            secondaryControl
                .frame(height: ScreenshotToolbarMetrics.secondaryRowHeight)
                .padding(.horizontal, ScreenshotToolbarMetrics.secondaryRowHorizontalPadding)
                .captureToolbarGlassSurface()
        }
    }

    /// 主按钮行自己是一条胶囊。格子来自 `ScreenshotToolbarComposition`，这里不再另列一份。
    private var mainToolRow: some View {
        HStack(spacing: 0) {
            ForEach(Array(ScreenshotToolbarComposition.mainRow.enumerated()), id: \.offset) { _, slot in
                toolbarSlot(slot)
            }
        }
    }

    @ViewBuilder
    private func toolbarSlot(_ slot: ScreenshotToolbarSlot) -> some View {
        switch slot {
        case let .tool(tool):
            toolButton(tool)
        case .translate:
            translationButton
        case .undo:
            actionButton(icon: "arrow.uturn.backward", help: "撤销", enabled: editor.canUndo) {
                onAction(.undo)
            }
        case .redo:
            actionButton(icon: "arrow.uturn.forward", help: "重做", enabled: editor.canRedo) {
                onAction(.redo)
            }
        case .save:
            actionButton(
                icon: "square.and.arrow.down",
                help: "保存",
                enabled: !editor.translationState.isRunning && !editor.isExporting
            ) {
                onAction(.saveRequested)
            }
        case .pin:
            actionButton(
                icon: "pin",
                help: "贴图",
                enabled: !editor.translationState.isRunning && !editor.isExporting
            ) {
                onAction(.pinRequested)
            }
        case .cancel:
            actionButton(
                icon: "xmark",
                help: "取消",
                // 取消不受翻译/导出状态限制：它们是唯一能退出会话的方式，
                // 灰掉就只剩 Esc 一条路（而 Esc 恰恰是最不容易被想到的）。
                enabled: true,
                iconColor: .red
            ) {
                onAction(.cancel)
            }
        case .confirm:
            actionButton(
                icon: "checkmark",
                help: "完成",
                enabled: !editor.translationState.isRunning && !editor.isExporting,
                iconColor: .green
            ) {
                onAction(.confirmRequested)
            }
        case .divider:
            toolbarDivider
        }
    }

    private func toolButton(_ tool: ScreenshotTool) -> some View {
        Button {
            let isDeselecting = editor.selectedTool == tool
            editor.selectTool(isDeselecting ? nil : tool)
            // 取消选中的那一下不能再上报「已选择某某工具」——状态栏会写着工具已激活，
            // 而编辑器里其实没有工具，用户照着提示去拖拽什么都不会发生。
            if !isDeselecting {
                onAction(.tool(tool))
            }
        } label: {
            Group {
                if tool == .text {
                    Text("T")
                        .font(
                            .system(
                                size: ScreenshotToolbarIconMetrics.textPointSize,
                                weight: .regular,
                                design: .serif
                            )
                        )
                } else if tool == .mosaic {
                    MosaicToolIcon(
                        color: Color.primary
                    )
                } else if tool == .eyedropper {
                    ScreenshotEyedropperIcon()
                } else {
                    Image(systemName: tool.icon)
                        .font(
                            .system(
                                size: ScreenshotToolbarIconMetrics.pointSize(for: tool.icon),
                                weight: .medium
                            )
                        )
                }
            }
            .foregroundStyle(Color.primary)
            .frame(
                width: ScreenshotToolbarIconMetrics.box,
                height: ScreenshotToolbarIconMetrics.box
            )
            .frame(
                width: ScreenshotToolbarMetrics.mainButtonWidth,
                height: ScreenshotToolbarMetrics.mainButtonSize
            )
            .captureToolbarSelection(
                isSelected: editor.selectedTool == tool,
                isHovered: hoveredTool == tool
            )
            // 保留完整矩形命中区，胶囊仅负责选中态外观。
            .contentShape(Rectangle())
        }
        .buttonStyle(JarvisPressButtonStyle(pressedScale: 0.94, pressedOpacity: 0.76))
        .animation(
            JarvisMotion.animation(JarvisMotion.hover, reduceMotion: reduceMotion),
            value: hoveredTool
        )
        .onHover { isHovering in
            withAnimation(
                JarvisMotion.animation(JarvisMotion.hover, reduceMotion: reduceMotion)
            ) {
                if isHovering {
                    hoveredTool = tool
                } else if hoveredTool == tool {
                    hoveredTool = nil
                }
            }
        }
        .help(tool.title)
        .accessibilityLabel(tool.title)
        .accessibilityAddTraits(editor.selectedTool == tool ? .isSelected : [])
        .disabled(editor.translationState.isRunning)
    }

    /// 点一下展开二级栏，再点一下收起。翻译本身由二级栏里的「开始翻译」发起。
    private var translationButton: some View {
        Button {
            editor.toggleTranslationMode()
        } label: {
            if editor.translationState.isRunning {
                ProgressView()
                    .controlSize(.small)
            } else {
                ScreenshotTranslationIcon(
                    isSelected: editor.translationMode,
                    selectedColor: .primary,
                    unselectedColor: .primary
                )
            }
        }
        .frame(
            width: ScreenshotToolbarMetrics.mainButtonWidth,
            height: ScreenshotToolbarMetrics.mainButtonSize
        )
        .captureToolbarSelection(isSelected: editor.translationMode, isHovered: isHoveringTranslation)
        .contentShape(Rectangle())
        .buttonStyle(JarvisPressButtonStyle(pressedScale: 0.94, pressedOpacity: 0.76))
        .animation(
            JarvisMotion.animation(JarvisMotion.hover, reduceMotion: reduceMotion),
            value: isHoveringTranslation
        )
        .onHover { isHoveringTranslation = $0 }
        .help("截图翻译")
        .accessibilityLabel("截图翻译")
        .accessibilityAddTraits(editor.translationMode ? .isSelected : [])
        .disabled(editor.translationState.isRunning)
    }

    @ViewBuilder
    private var secondaryControl: some View {
        if editor.translationMode {
            translationControl
        } else if editor.selectedTool == .arrow {
            arrowStyleControl
        } else if editor.selectedTool == .rectangle {
            rectangleStyleControl
        } else if editor.selectedTool == .pen {
            penStyleControl
        } else if editor.selectedTool == .mosaic {
            mosaicStyleControl
        } else if editor.selectedTool == .text || editor.selectedTool == .comment {
            textStyleControl
        }
    }

    private var translationControl: some View {
        HStack(spacing: 8) {
            Text("目标语言")
                .font(JarvisTypography.control)
                .foregroundStyle(Color.secondary)

            TranslationLanguageChip(
                title: editor.translationTargetLanguage.title,
                selected: editor.translationTargetLanguage
            ) { language in
                editor.translationTargetLanguage = language
                UserDefaults.standard.set(
                    language.rawValue,
                    forKey: ScreenshotTranslationConfiguration.targetLanguageKey
                )
            }

            SecondaryCapsuleButton(
                title: editor.translationActionTitle,
                isProminent: true,
                isEnabled: !editor.translationState.isRunning
            ) {
                onAction(.startTranslation)
            }

            SecondaryCapsuleButton(
                title: editor.translationVisible ? "显示原文" : "显示译文",
                isEnabled: !editor.translationState.isRunning && !editor.translationBlocks.isEmpty
            ) {
                onAction(.toggleTranslationVisibility)
            }
        }
    }

    private var arrowStyleControl: some View {
        strokeStyleControl(color: editor.arrowColor, width: $editor.arrowLineWidth) { color in
            editor.arrowColor = color
        }
    }

    private var rectangleStyleControl: some View {
        strokeStyleControl(color: editor.rectangleColor, width: $editor.rectangleLineWidth) { color in
            editor.rectangleColor = color
        }
    }

    private var penStyleControl: some View {
        strokeStyleControl(color: editor.penColor, width: $editor.penLineWidth) { color in
            editor.penColor = color
        }
    }

    private func strokeStyleControl(
        color: ScreenshotTextColor,
        width: Binding<CGFloat>,
        setColor: @escaping (ScreenshotTextColor) -> Void
    ) -> some View {
        HStack(spacing: 8) {
            colorButtons(selected: color, action: setColor)
            secondaryDivider
            ScreenshotStrokeStagePicker(width: width)
        }
    }

    /// 马赛克的全部控件装在同一条胶囊里：模式、效果、笔触是一个整体的工具设置，
    /// 原来各占一块玻璃再加一条裸滑杆，看着像三件互不相干的东西。
    private var mosaicStyleControl: some View {
        HStack(spacing: 8) {
            mosaicModePicker

            secondaryDivider

            mosaicEffectPicker

            if editor.mosaicMode == .brush {
                secondaryDivider
                mosaicBrushSizeControl
            }
        }
    }

    private var mosaicModePicker: some View {
        HStack(spacing: 2) {
            ForEach(ScreenshotMosaicMode.allCases) { mode in
                ScreenshotToolbarOptionButton(
                    icon: mode.icon,
                    title: mode.title,
                    selected: editor.mosaicMode == mode,
                    help: mode.title
                ) {
                    editor.mosaicMode = mode
                }
            }
        }
    }

    private var mosaicEffectPicker: some View {
        HStack(spacing: 2) {
            ForEach(ScreenshotMosaicStyle.allCases) { style in
                ScreenshotToolbarOptionButton(
                    icon: style.icon,
                    title: style.title,
                    selected: editor.mosaicStyle == style,
                    help: style.title
                ) {
                    editor.mosaicStyle = style
                }
            }
        }
    }

    /// 二级行里分组之间的竖线。
    private var secondaryDivider: some View {
        Rectangle()
            .fill(ScreenshotToolbarDivider.color)
            .frame(width: 1, height: 22)
    }

    private var mosaicBrushSizeControl: some View {
        HStack(spacing: 6) {
            Text("笔触")
                .font(JarvisTypography.control)
                .foregroundStyle(Color.secondary)

            Image(systemName: "circle.fill")
                .font(.system(size: 7))
                .foregroundStyle(Color.secondary)

            Slider(value: $editor.mosaicBrushSize, in: 8 ... 72, step: 2)
                .frame(width: 76)

            Image(systemName: "circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(Color.secondary)
        }
    }

    private var textStyleControl: some View {
        HStack(spacing: 8) {
            colorButtons(
                selected: editor.textColor,
                colors: editor.selectedTool == .comment
                    ? ScreenshotTextColor.allCases.filter { $0 != .white }
                    : ScreenshotTextColor.allCases
            ) { color in
                editor.textColor = color
            }

            secondaryDivider

            if editor.selectedTool != .comment {
                HStack(spacing: 2) {
                    ScreenshotToolbarOptionButton(
                        icon: "bold",
                        selected: editor.textBold,
                        help: "粗体"
                    ) {
                        editor.textBold.toggle()
                    }
                    ScreenshotToolbarOptionButton(
                        icon: "italic",
                        selected: editor.textItalic,
                        help: "斜体"
                    ) {
                        editor.textItalic.toggle()
                    }
                    ScreenshotToolbarOptionButton(
                        icon: "strikethrough",
                        selected: editor.textStrikethrough,
                        help: "删除线"
                    ) {
                        editor.textStrikethrough.toggle()
                    }
                }

                secondaryDivider
            }

            HStack(spacing: 2) {
                ForEach(ScreenshotTextSize.options) { option in
                    ScreenshotToolbarOptionButton(
                        title: option.title,
                        selected: editor.textFontSize == option.size,
                        help: option.title
                    ) {
                        editor.textFontSize = option.size
                    }
                }
            }
        }
    }

    private func colorButtons(
        selected: ScreenshotTextColor,
        colors: [ScreenshotTextColor] = ScreenshotTextColor.allCases,
        action: @escaping (ScreenshotTextColor) -> Void
    ) -> some View {
        HStack(spacing: 5) {
            ForEach(colors) { color in
                Button {
                    action(color)
                } label: {
                    Circle()
                        .fill(color.color)
                        .frame(width: 15, height: 15)
                        .overlay {
                            Circle()
                                .stroke(
                                    selected == color ? Color.jarvisAccent : Color.primary.opacity(0.2),
                                    lineWidth: selected == color ? 2 : 1
                                )
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(JarvisPressButtonStyle(pressedScale: 0.94, pressedOpacity: 0.76))
                .help(color.title)
                .accessibilityLabel(color.title)
                .accessibilityValue(selected == color ? "已选择" : "")
            }
        }
    }

    private func actionButton(
        icon: String,
        help: String,
        enabled: Bool = true,
        iconColor: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        let actionKind = help
        return Button(action: action) {
            Image(systemName: icon)
                .font(
                    .system(
                        size: ScreenshotToolbarIconMetrics.pointSize(for: icon),
                        weight: .medium
                    )
                )
                .foregroundStyle(iconColor ?? .primary)
                .frame(
                    width: ScreenshotToolbarIconMetrics.box,
                    height: ScreenshotToolbarIconMetrics.box
                )
                .frame(
                    width: ScreenshotToolbarMetrics.mainButtonWidth,
                    height: ScreenshotToolbarMetrics.mainButtonSize
                )
                .captureToolbarSelection(isSelected: false, isHovered: hoveredAction == actionKind)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(
            JarvisMotion.animation(JarvisMotion.hover, reduceMotion: reduceMotion),
            value: hoveredAction
        )
        .onHover { isHovering in
            withAnimation(
                JarvisMotion.animation(JarvisMotion.hover, reduceMotion: reduceMotion)
            ) {
                if isHovering {
                    hoveredAction = actionKind
                } else if hoveredAction == actionKind {
                    hoveredAction = nil
                }
            }
        }
        .help(help)
        .accessibilityLabel(help)
        .disabled(!enabled)
    }

    private var toolbarDivider: some View {
        Rectangle()
            .fill(ScreenshotToolbarDivider.color)
            .frame(width: ScreenshotToolbarMetrics.dividerLineWidth, height: 24)
            .padding(.horizontal, ScreenshotToolbarMetrics.dividerHorizontalPadding)
    }
}
