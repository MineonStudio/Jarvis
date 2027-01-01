import AppKit
import SwiftUI

/// 玻璃胶囊选项。主窗口工具栏和截图里的目标语言菜单共用选中、悬浮和依次展开。
struct JarvisDropdownPillMenuList: View {
    let options: [JarvisDropdownOption]
    let selectionID: String?
    let showsSelectedOption: Bool
    let controlWidth: CGFloat
    var searchThreshold: Int?
    var maximumHeight: CGFloat = 400
    let onSelect: (String) -> Void

    @Environment(\.jarvisFlatControls) private var usesFlatControls
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealsOptions = false
    @State private var highlightedOptionID: String?
    @State private var searchText = ""
    @FocusState private var searchFocused: Bool

    private var showsSearch: Bool {
        searchThreshold.map { options.count > $0 } ?? false
    }

    private var menuOptions: [JarvisDropdownOption] {
        showsSelectedOption ? options : options.filter { $0.id != selectionID }
    }

    private var visibleOptions: [JarvisDropdownOption] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? menuOptions : menuOptions.filter { $0.title.localizedStandardContains(query) }
    }

    private var availableOptionsHeight: CGFloat {
        // Search menus reserve space for their field, result count and padding.
        maximumHeight - (showsSearch ? 86 : JarvisDropdownMetrics.menuEdgePadding * 2)
    }

    var body: some View {
        VStack(spacing: JarvisSpacing.controlGap) {
            if showsSearch {
                HStack(spacing: JarvisSpacing.iconGap) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索模型", text: $searchText)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        .accessibilityLabel("搜索模型")
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除搜索")
                    }
                }
                .padding(JarvisSpacing.controlGap)
                .background(
                    usesFlatControls
                        ? AnyShapeStyle(SettingsSurface.controlFill)
                        : AnyShapeStyle(.regularMaterial),
                    in: usesFlatControls
                        ? AnyShape(Capsule())
                        : AnyShape(RoundedRectangle(cornerRadius: 8))
                )
                Text("\(visibleOptions.count) / \(options.count) 个模型")
                    .font(JarvisTypography.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if showsSearch || JarvisDropdownMetrics.optionListHeight(count: menuOptions.count) > availableOptionsHeight {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: JarvisDropdownMetrics.optionSpacing) {
                            if visibleOptions.isEmpty {
                                Text("没有匹配的模型")
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, minHeight: 48)
                            } else {
                                optionButtons
                            }
                        }
                    }
                    .scrollIndicators(.visible)
                    .frame(height: JarvisDropdownMetrics.wholeOptionRowsHeight(
                        count: menuOptions.count, availableHeight: availableOptionsHeight
                    ))
                    .onAppear {
                        if let selectionID {
                            proxy.scrollTo(selectionID, anchor: .center)
                        }
                    }
                    .onChange(of: searchText) { _, _ in
                        if let first = visibleOptions.first {
                            proxy.scrollTo(first.id, anchor: .top)
                        }
                    }
                }
            } else {
                optionRows
            }
        }
        .frame(width: controlWidth, alignment: .leading)
        .padding(JarvisDropdownMetrics.menuEdgePadding)
        .background {
            if usesFlatControls {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.jarvisPanel)
            }
        }
        .task {
            await Task.yield()
            revealsOptions = true
            searchFocused = showsSearch
        }
        .onDisappear { highlightedOptionID = nil }
    }

    private var optionRows: some View {
        VStack(alignment: .leading, spacing: JarvisDropdownMetrics.optionSpacing) {
            optionButtons
        }
        .frame(width: controlWidth, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var optionButtons: some View {
        ForEach(visibleOptions) { option in
            let isSelected = selectionID == option.id
            let isHighlighted = highlightedOptionID == option.id

            Button {
                onSelect(option.id)
            } label: {
                HStack(spacing: JarvisSpacing.controlGap) {
                    if let colorHex = option.colorHex,
                       let color = Self.color(fromHex: colorHex)
                    {
                        Circle()
                            .fill(color)
                            .frame(width: 12, height: 12)
                            .overlay(Circle().stroke(Color.primary.opacity(0.22), lineWidth: 0.7))
                            .accessibilityHidden(true)
                    }
                    Text(option.title)
                }
            }
            .buttonStyle(
                JarvisDropdownPillButtonStyle(
                    controlWidth: controlWidth,
                    isSelected: isSelected,
                    isHighlighted: isHighlighted
                )
            )
            .accessibilityLabel(option.title)
            .opacity(revealsOptions ? 1 : 0)
            .offset(y: revealsOptions ? 0 : -8)
            .animation(
                JarvisMotion.animation(
                    JarvisMotion.content.delay(
                        options.count > 10 ? 0 : Double(visibleOptions.firstIndex(of: option) ?? 0) * 0.045
                    ),
                    reduceMotion: reduceMotion
                ),
                value: revealsOptions
            )
            .id(option.id)
            .onHover { isHovering in
                withAnimation(
                    JarvisMotion.animation(
                        JarvisMotion.hover,
                        reduceMotion: reduceMotion
                    )
                ) {
                    highlightedOptionID = isHovering ? option.id : nil
                }
            }
        }
    }

    private static func color(fromHex hex: String) -> Color? {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        return Color(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: 1
        )
    }
}

private struct JarvisDropdownPillButtonStyle: ButtonStyle {
    let controlWidth: CGFloat
    let isSelected: Bool
    let isHighlighted: Bool

    @Environment(\.jarvisFlatControls) private var usesFlatControls
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(isSelected ? JarvisTypography.controlEmphasis : JarvisTypography.control)
            .foregroundStyle(
                isSelected
                    ? Color.white
                    : Color.primary
            )
            .lineLimit(1)
            .padding(.horizontal, JarvisDropdownMetrics.horizontalPadding)
            .frame(
                width: controlWidth,
                height: JarvisToolbarMetrics.controlSize,
                alignment: .leading
            )
            .contentShape(Capsule())
            .modifier(JarvisDropdownOptionSurface(
                usesFlatControls: usesFlatControls,
                isSelected: isSelected
            ))
            .overlay {
                if isHighlighted, !isSelected {
                    Capsule()
                        .fill(JarvisMotion.hoverPillTint)
                        .allowsHitTesting(false)
                }
            }
            .opacity(configuration.isPressed ? 0.78 : 1)
            .scaleEffect(
                reduceMotion || usesFlatControls
                    ? 1
                    : (isHighlighted ? JarvisDropdownMetrics.hoverScale : (configuration.isPressed ? 0.98 : 1)),
                anchor: .center
            )
            .animation(
                JarvisMotion.animation(
                    JarvisMotion.buttonPress,
                    reduceMotion: reduceMotion
                ),
                value: configuration.isPressed
            )
            .animation(
                JarvisMotion.animation(
                    JarvisMotion.hover,
                    reduceMotion: reduceMotion
                ),
                value: isHighlighted
            )
    }
}

/// Settings menu rows have no resting fill; the menu owns the solid backdrop.
/// Other dropdowns retain their existing glass option surfaces.
private struct JarvisDropdownOptionSurface: ViewModifier {
    let usesFlatControls: Bool
    let isSelected: Bool

    func body(content: Content) -> some View {
        if usesFlatControls {
            content.background(
                isSelected ? Color.jarvisAccent : .clear,
                in: Capsule()
            )
        } else {
            // Keep the glass identity stable while the pointer moves between rows.
            content.jarvisGlass(
                tint: isSelected ? Color.jarvisAccent : nil,
                in: Capsule(),
                interactive: false
            )
        }
    }
}
