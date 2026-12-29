import JarvisDesignSystem
import SwiftUI

public struct TransferSearch: Equatable {
    public var query = "" {
        didSet {
            if query != oldValue {
                offset = 0
            }
        }
    }

    private var offset = 0

    public init() {}

    public mutating func advance(by step: Int = 1) {
        offset += step
    }

    func index(count: Int) -> Int? {
        guard count > 0 else { return nil }
        return (offset % count + count) % count
    }
}

enum TransferChatTime {
    static func dayLabel(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let year = calendar.component(.year, from: date)
        let prefix = year == calendar.component(.year, from: now) ? "" : "\(year)年"
        return "\(prefix)\(calendar.component(.month, from: date))月\(calendar.component(.day, from: date))日"
    }

    static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
    }
}

struct TransferListContent {
    let messages: [Transfer]
    let matches: [UUID]
    let index: Int?

    var target: UUID? {
        index.map { matches[$0] }
    }

    init(_ transfers: [Transfer], search: TransferSearch) {
        let term = search.query.trimmingCharacters(in: .whitespacesAndNewlines)
        var history = [Transfer]()
        var active = [Transfer]()
        for item in transfers.reversed() {
            if item.isInProgress {
                active.append(item)
            } else {
                history.append(item)
            }
        }
        messages = history + active
        matches = term.isEmpty ? [] : messages.reversed().compactMap { item in
            let found = item.name.localizedStandardContains(term)
                || item.textContent?.localizedStandardContains(term) == true
                || item.targetDeviceIP?.localizedStandardContains(term) == true
            return found ? item.id : nil
        }
        index = search.index(count: matches.count)
    }
}

@MainActor
struct TransferTaskPanel: View {
    @ObservedObject var store: ShareStore
    @Binding var search: TransferSearch
    @State private var highlight: UUID?
    @State private var pendingDelete: Transfer?
    @Environment(\.colorScheme) private var scheme
    @State private var nearBottom = true

    var body: some View {
        let list = TransferListContent(store.transfers, search: search)
        VStack(spacing: JarvisSpacing.itemGap) {
            header(list)
            if list.messages.isEmpty {
                emptyState
            } else {
                conversation(list)
            }
            TransferComposer(store: store)
        }
        .padding(JarvisSpacing.panelInset)
        .background(scheme == .dark ? Color(white: 0.155) : Color(red: 0.963, green: 0.967, blue: 0.974))
        .modifier(TransferFileDrop(store: store))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .confirmationDialog(
            "删除这条传输记录？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: {
                    if !$0 {
                        pendingDelete = nil
                    }
                }
            ),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { item in
            Button("删除", role: .destructive) { store.delete(item.id) }
            Button("取消", role: .cancel) {}
        } message: { item in
            if let url = item.resourceURL, store.isManagedFile(url), FileManager.default.fileExists(atPath: url.path) {
                Text("同时删除 Jarvis 传输目录中的“\(url.lastPathComponent)”。此操作无法撤销。")
            } else {
                Text("只删除这条记录，无法撤销。")
            }
        }
    }

    private struct ConversationGeometry: Equatable {
        let height: CGFloat
        let atBottom: Bool
        let clipped: Bool

        init(_ geometry: ScrollGeometry) {
            height = geometry.contentSize.height
            atBottom = height - geometry.visibleRect.maxY < 48
            clipped = height - geometry.visibleRect.maxY > 1
        }
    }

    private func conversation(_ list: TransferListContent) -> some View {
        let messages = list.messages
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: JarvisSpacing.itemGap) {
                    ForEach(Array(messages.enumerated()), id: \.element.id) { index, transfer in
                        VStack(spacing: JarvisSpacing.itemGap) {
                            if let date = transfer.createdAt, index == 0 || !sameDay(messages[index - 1].createdAt, date) {
                                Text(TransferChatTime.dayLabel(date))
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.primary.opacity(0.78))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                                    .frame(maxWidth: .infinity)
                            }
                            row(transfer)
                        }
                        .id(transfer.id)
                    }
                }
                .padding(.horizontal, JarvisSpacing.controlGap)
                .padding(.vertical, JarvisSpacing.textGap)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .onScrollGeometryChange(for: ConversationGeometry.self, of: { ConversationGeometry($0) }, action: { previous, current in
                // A thumbnail can finish loading after the last message was inserted.
                if previous.atBottom, current.clipped, current.height > previous.height, let last = messages.last, list.target == nil {
                    reader.scrollTo(last.id, anchor: .bottom)
                } else {
                    nearBottom = current.atBottom
                }
            })
            .task(id: list.target) {
                highlight = nil
                guard let id = list.target else { return }
                do {
                    try await Task.sleep(for: .milliseconds(140))
                    reader.scrollTo(id, anchor: .center)
                    try await Task.sleep(for: .milliseconds(80))
                    highlight = id
                    try await Task.sleep(for: .milliseconds(520))
                    highlight = nil
                } catch { return }
            }
            .onChange(of: messages.last?.id) { _, latest in
                if let latest, nearBottom, list.target == nil {
                    reader.scrollTo(latest, anchor: .bottom)
                }
            }
            .overlay(alignment: .bottom) {
                if !nearBottom, let latest = messages.last {
                    Button { reader.scrollTo(latest.id, anchor: .bottom) } label: {
                        Label("回到最新", systemImage: "arrow.down")
                    }
                    .buttonStyle(TransferFlatButtonStyle())
                    .padding(.bottom, JarvisSpacing.controlGap)
                }
            }
        }
    }

    private func sameDay(_ previous: Date?, _ current: Date) -> Bool {
        guard let previous else { return false }
        return Calendar.current.isDate(previous, inSameDayAs: current)
    }

    private func header(_ list: TransferListContent) -> some View {
        HStack(spacing: JarvisSpacing.itemGap) {
            Label("传输记录", systemImage: "arrow.left.arrow.right")
                .font(.system(size: 17, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(list.messages.count, format: .number)
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Color.primary.opacity(0.055), in: Capsule())
            Spacer(minLength: 0)
            if store.running, !store.connectedDevices.isEmpty {
                destinationMenu
            }
            if !search.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                searchResults(list)
                Button { search.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("结束搜索")
                    .accessibilityLabel("结束搜索")
            }
        }
        .frame(height: 26)
    }

    private var destinationMenu: some View {
        Menu {
            ForEach(store.connectedDevices) { device in
                Button { store.selectedDeviceIP = device.id } label: {
                    if device.id == store.selectedDeviceIP {
                        Label(device.ipAddress, systemImage: "checkmark")
                    } else {
                        Text(device.ipAddress)
                    }
                }
            }
        } label: {
            Label(store.selectedDeviceIP ?? "选择设备", systemImage: "iphone")
        }
        .menuStyle(.borderlessButton)
        .foregroundStyle(.tint)
        .fixedSize()
        .disabled(!store.canStartTask)
        .help("选择发送目标")
    }

    private func searchResults(_ list: TransferListContent) -> some View {
        HStack(spacing: JarvisSpacing.itemGap) {
            if let index = list.index {
                Text("\(index + 1) / \(list.matches.count)").monospacedDigit().foregroundStyle(.secondary)
                Button { search.advance() } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(.plain).help("上一条匹配消息")
                Button { search.advance(by: -1) } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(.plain).help("下一条匹配消息")
            } else {
                Text("没有匹配的消息").foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ transfer: Transfer) -> some View {
        TransferRow(
            transfer: transfer,
            canResend: store.canStartTask,
            highlighted: highlight == transfer.id,
            onCancel: { store.cancel(transfer.id) },
            onOpen: { store.openResource(transfer) },
            onResend: { store.resend(transfer) },
            onCopy: { store.copyResource(transfer) },
            onDelete: { pendingDelete = transfer }
        )
    }

    private var emptyHint: String {
        if !store.running {
            return "点击左上角的「启动共享」，再用另一台设备扫码。"
        }
        if store.selectedDeviceIP == nil {
            return "在同一局域网内扫码，或在浏览器中打开上方链接。"
        }
        return store.canStartTask ? "也可以点击加号选择文件，或在下方输入文字。" : "正在准备传输…"
    }

    private var emptyState: some View {
        VStack(spacing: JarvisSpacing.controlGap) {
            Image(systemName: store.canStartTask ? "doc.badge.plus" : "laptopcomputer.and.iphone")
                .font(.system(size: 28, weight: .medium)).foregroundStyle(.tint)
                .frame(width: 60, height: 60)
                .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 18))
            Text(store.canStartTask ? "拖入文件即可发送" : "连接另一台设备").font(.headline)
            Text(emptyHint).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
