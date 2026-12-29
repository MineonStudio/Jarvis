import SwiftUI

enum SidebarOrder {
    static let items: [AppSection] = [
        .aiConversation, .skill(.screenshot), .skill(.screenRecording), .skill(.clipboard),
        .skill(.meetingNotes), .skill(.resume), .skill(.lanTransfer), .skill(.wallpaper), .entertainment
    ]

    static func resolve(_ saved: String) -> [AppSection] {
        var remaining = items
        let ordered = saved.split(separator: ",").compactMap { id -> AppSection? in
            guard let index = remaining.firstIndex(where: { $0.id == id }) else { return nil }
            return remaining.remove(at: index)
        }
        return ordered + remaining
    }

    static func moving(_ item: AppSection, in order: [AppSection], by distance: Int) -> [AppSection] {
        guard let from = order.firstIndex(of: item) else { return order }
        var result = order
        result.remove(at: from)
        result.insert(item, at: min(result.count, max(0, from + distance)))
        return result
    }
}

struct SidebarPress {
    static let holdDuration: TimeInterval = 0.35
    let item: AppSection
    let start: Date
    private(set) var isCancelled = false
    private(set) var isDragging = false
    private(set) var translation: CGFloat = 0

    var holdDeadline: Date {
        start.addingTimeInterval(Self.holdDuration)
    }

    mutating func update(at time: Date, translation movement: CGSize) {
        guard !isCancelled else { return }
        if time >= holdDeadline {
            isDragging = true
        }
        if isDragging {
            translation = movement.height
        } else if hypot(movement.width, movement.height) > 8 {
            isCancelled = true
        }
    }
}

struct JarvisSidebarNavigation: View {
    @Binding var selection: AppSection
    let showSearch: () -> Void
    @AppStorage("sidebar.order.v1") private var saved = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var indicator
    @GestureState private var isPressing = false
    @State private var press: SidebarPress?

    private var drag: SidebarPress? {
        press?.isDragging == true ? press : nil
    }

    private var stride: CGFloat {
        JarvisMetrics.sidebarRowHeight + JarvisMetrics.sidebarItemSpacing
    }

    private var items: [AppSection] {
        SidebarOrder.resolve(saved)
    }

    var body: some View {
        VStack(spacing: 0) {
            searchButton
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: JarvisMetrics.sidebarItemSpacing) {
                        row(.home).id(AppSection.home)
                        ForEach(items) { item in
                            sortableRow(item)
                        }
                    }
                    .padding(.horizontal, JarvisMetrics.sidebarContentPadding)
                    .padding(.vertical, 6)
                    .animation(JarvisMotion.animation(JarvisMotion.selection, reduceMotion: reduceMotion), value: selection)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: selection) { _, next in
                    if next == .home || items.contains(next) {
                        scroll.scrollTo(next)
                    }
                }
            }
            row(.settings).padding(JarvisMetrics.sidebarContentPadding)
        }
        .background(Color.primary.opacity(0.026).ignoresSafeArea())
        .onChange(of: isPressing) { _, pressing in
            if !pressing {
                press = nil
            }
        }
        .task(id: press?.start) {
            guard let active = press else { return }
            // DragGesture timestamps can be uptime-based. Only compare them with other event times.
            try? await Task.sleep(for: .seconds(SidebarPress.holdDuration))
            guard !Task.isCancelled, press?.start == active.start, press?.isDragging == false else { return }
            press?.update(at: active.holdDeadline, translation: .zero)
        }
    }

    private var searchButton: some View {
        Button(action: showSearch) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                Text("快速前往")
                Spacer(minLength: 0)
                Text("⌘K").font(.system(size: 11, weight: .medium))
            }
            .font(JarvisTypography.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Color.primary.opacity(0.055), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(JarvisPressButtonStyle())
        .keyboardShortcut("k", modifiers: .command)
        .accessibilityLabel("快速前往")
        .help("查找工具和设置 (⌘K)")
        .padding(.horizontal, JarvisMetrics.sidebarContentPadding)
        .padding(.vertical, 8)
    }

    private func row(_ item: AppSection) -> some View {
        SidebarRow(title: item.navigationTitle, icon: item.icon, selected: selection == item, indicator: indicator) {
            selection = item
        }
    }

    private func sortableRow(_ item: AppSection) -> some View {
        let dragging = drag?.item == item
        return row(item)
            .contentShape(Rectangle())
            .highPriorityGesture(rowGesture(item))
            .allowsWindowActivationEvents(true)
            .accessibilityHint("长按后上下拖动排序，或使用右键菜单")
            .background {
                if dragging {
                    Capsule().fill(Color.jarvisPanel)
                        .shadow(color: .black.opacity(0.16), radius: 5, y: 3)
                }
            }
            .overlay {
                if dragging {
                    Capsule().strokeBorder(Color.jarvisAccent.opacity(0.55), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(dragging && !reduceMotion ? 1.035 : 1)
            .animation(JarvisMotion.animation(JarvisMotion.buttonPress, reduceMotion: reduceMotion), value: dragging)
            .contextMenu {
                Button("移到顶部") { move(item, by: -items.count) }.disabled(items.first == item)
                Button("上移") { move(item, by: -1) }.disabled(items.first == item)
                Button("下移") { move(item, by: 1) }.disabled(items.last == item)
                Divider()
                Button("恢复默认顺序") { saved = "" }.disabled(items == SidebarOrder.items)
            }
            .zIndex(dragging ? 1 : 0)
            .offset(y: offset(for: item))
            .animation(dragging ? nil : JarvisMotion.animation(JarvisMotion.hover, reduceMotion: reduceMotion), value: drag?.translation)
    }

    private func rowGesture(_ item: AppSection) -> some Gesture {
        // One recognizer owns the entire press so releasing a drag cannot open a tool.
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($isPressing) { _, pressing, _ in pressing = true }
            .onChanged { value in
                if press == nil {
                    press = SidebarPress(item: item, start: value.time)
                }
                press?.update(at: value.time, translation: value.translation)
            }
            .onEnded { value in
                defer { press = nil }
                guard var active = press, active.item == item else { return }
                active.update(at: value.time, translation: value.translation)
                if active.isDragging {
                    move(item, by: Int((active.translation / stride).rounded()))
                } else if !active.isCancelled {
                    selection = item
                }
            }
    }

    private func offset(for item: AppSection) -> CGFloat {
        guard let drag, let current = items.firstIndex(of: item) else { return 0 }
        if item == drag.item {
            return max(-CGFloat(current) * stride, min(drag.translation, CGFloat(items.count - current - 1) * stride))
        }
        let reordered = SidebarOrder.moving(drag.item, in: items, by: Int((drag.translation / stride).rounded()))
        return CGFloat((reordered.firstIndex(of: item) ?? current) - current) * stride
    }

    private func move(_ item: AppSection, by distance: Int) {
        let order = SidebarOrder.moving(item, in: items, by: distance)
        guard order != items else { return }
        withAnimation(JarvisMotion.animation(JarvisMotion.selection, reduceMotion: reduceMotion)) {
            saved = order.map(\.id).joined(separator: ",")
        }
    }
}

struct SettingsNavigation: View {
    @Binding var selection: SettingsSection
    @Namespace private var indicator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        let pages = SettingsSection.matching(query)
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Button { focused = true } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.plain)
                    .keyboardShortcut("f", modifiers: .command)
                    .accessibilityLabel("搜索设置")
                TextField("搜索设置", text: $query)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit {
                        if let first = pages.first {
                            select(first)
                        }
                    }
                    .onExitCommand { query = ""; focused = false }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除搜索")
                }
            }
            .font(JarvisTypography.caption)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Color.primary.opacity(0.055), in: Capsule())
            .padding(JarvisMetrics.sidebarContentPadding)
            ScrollView {
                VStack(spacing: JarvisMetrics.sidebarItemSpacing) {
                    if pages.isEmpty {
                        Text("未找到设置项").font(.caption).foregroundStyle(.secondary).padding(.top, 12)
                    }
                    ForEach(pages) { item in
                        SidebarRow(title: item.title, icon: item.icon, selected: selection == item, indicator: indicator) {
                            select(item)
                        }
                    }
                }
                .padding(.horizontal, JarvisMetrics.sidebarContentPadding)
                .animation(JarvisMotion.animation(JarvisMotion.selection, reduceMotion: reduceMotion), value: selection)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func select(_ item: SettingsSection) {
        selection = item
        query = ""
        focused = false
    }
}

private struct SidebarRow: View {
    let title: String
    let icon: String
    let selected: Bool
    let indicator: Namespace.ID
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .symbolVariant(selected ? .fill : .none)
                    .foregroundStyle(selected ? Color.white : Color.jarvisAccent.opacity(0.82))
                    .frame(width: 18)
                Text(title)
                    .font(selected ? JarvisTypography.controlEmphasis : JarvisTypography.control)
                    .foregroundStyle(selected ? Color.white : Color.primary.opacity(hovered ? 1 : 0.78))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: JarvisMetrics.sidebarRowHeight)
            .background {
                if selected {
                    Capsule().fill(JarvisMotion.selectionPillTint)
                        .matchedGeometryEffect(id: "selection", in: indicator)
                } else {
                    Capsule().fill(hovered ? JarvisMotion.hoverPillTint : .clear)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(JarvisPressButtonStyle())
        .onHover { hovered = $0 }
        .animation(JarvisMotion.animation(JarvisMotion.hover, reduceMotion: reduceMotion), value: hovered)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
