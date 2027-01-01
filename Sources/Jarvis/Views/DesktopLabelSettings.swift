import SwiftUI

struct DesktopLabelSettings: View {
    private struct DisplayGroup: Identifiable {
        let id: String
        let title: String
        let entries: [(DesktopSpace, DesktopLabel)]
    }

    @Environment(AppModel.self) private var app
    @State private var groups: [DisplayGroup] = []
    @State private var drafts: [String: String] = [:]
    @FocusState private var focusedID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: JarvisSpacing.sectionGap) {
            if !app.accessibilityPermissionGranted {
                SettingsContentPanel {
                    HStack {
                        Text("开启辅助功能权限后，标签会显示在调度中心的桌面缩略图上。")
                        Spacer()
                        Button("开启辅助功能", action: app.requestAccessibilityPermission)
                            .buttonStyle(JarvisSecondaryButtonStyle())
                    }
                }
            }
            if groups.isEmpty {
                SettingsContentPanel {
                    HStack {
                        Text("暂时无法读取桌面。").foregroundStyle(.secondary)
                        Spacer()
                        Button("重试", action: reload).buttonStyle(JarvisSecondaryButtonStyle())
                    }
                }
            } else {
                ForEach(groups) { group in
                    SettingsSectionCard(group.title) {
                        VStack(spacing: JarvisSpacing.itemGap) {
                            ForEach(group.entries, id: \.0.id) { space, label in
                                if space.id != group.entries.first?.0.id {
                                    Divider()
                                }
                                row(space, label: label)
                            }
                        }
                    }
                }
                Text("按回车或移开焦点自动保存，留空恢复默认名称。每个标签最多 20 个字符。")
                    .font(SettingsTypography.itemSubtitle)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: DesktopSpaceLabels.didExitMissionControl)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in reload() }
        .onChange(of: focusedID) { previous, _ in
            if let previous {
                save(previous)
            }
        }
        .onDisappear {
            for id in drafts.keys {
                save(id)
            }
        }
    }

    private func row(_ space: DesktopSpace, label: DesktopLabel) -> some View {
        HStack(spacing: JarvisSpacing.itemGap) {
            Text(space.title).font(SettingsTypography.itemTitle)
            Spacer()
            TextField("默认名称", text: Binding(
                get: { drafts[space.id] ?? label.title },
                set: { drafts[space.id] = $0 }
            ))
            .accessibilityLabel(space.title)
            .textFieldStyle(.plain)
            .padding(.horizontal, 14)
            .frame(maxWidth: 280, minHeight: SettingsFormMetrics.controlHeight)
            .glassEffect(.regular, in: Capsule())
            .focused($focusedID, equals: space.id)
            .onSubmit { focusedID = nil }
            .onExitCommand {
                drafts[space.id] = nil
                focusedID = nil
            }
        }
    }

    private func save(_ id: String) {
        guard let name = drafts.removeValue(forKey: id) else { return }
        app.desktopLabels.rename(id, to: name)
        reload()
    }

    private func reload() {
        let byDisplay = Dictionary(grouping: app.desktopLabels.currentLabels()) { $0.0.display.uuid }
        groups = byDisplay.values.sorted { $0[0].0.number < $1[0].0.number }.enumerated().map { index, entries in
            let display = entries[0].0.display
            let screen = NSScreen.screens.first { screen in
                guard let id = screen.deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID else { return false }
                return CGDisplayBounds(id) == display.bounds
            }
            let title = "显示器 \(index + 1)" + (screen.map { " · \($0.localizedName)" } ?? "")
            return DisplayGroup(id: display.uuid, title: title, entries: entries)
        }
    }
}
