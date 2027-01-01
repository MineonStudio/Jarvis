import SwiftUI

struct QuickDestination: Identifiable, Equatable {
    let section: AppSection
    let settings: SettingsSection?
    let keywords: String

    var id: String {
        settings.map { "settings.\($0.rawValue)" } ?? section.id
    }

    var title: String {
        settings?.title ?? section.navigationTitle
    }

    var icon: String {
        settings?.icon ?? section.icon
    }

    var category: String {
        settings != nil ? "设置" : (section.skill != nil ? "工具" : "页面")
    }

    private init(_ section: AppSection, _ aliases: String, settings: SettingsSection? = nil) {
        self.section = section
        self.settings = settings
        keywords = aliases
    }

    private static let index: [Self] = [
        Self(.home, "首页 sy shouye home"),
        Self(.aiConversation, "对话 ai 聚合 aijh aijuhe chat"),
        Self(.skill(.screenshot), "截屏 翻译 识别文字 jt jietu screenshot ocr"),
        Self(.skill(.screenRecording), "录屏 录制 pm lz pmlz pingmuluzhi lp luping recording"),
        Self(.skill(.clipboard), "剪切板 复制 jtb jiantieban clipboard"),
        Self(.skill(.windowLayout), "分屏 窗口排列 ckbj chuangkoubuju layout"),
        Self(.skill(.meetingNotes), "会议纪要 录音 转写 hyjl huiyijilu meeting"),
        Self(.skill(.resume), "简历模板 jlzz jianlizhizuo resume"),
        Self(.skill(.lanTransfer), "局域网 传文件 wjcs wenjianchuanshu transfer"),
        Self(.skill(.wallpaper), "桌面 壁纸 zmbz zhuomianbizhi wallpaper"),
        Self(.entertainment, "视频 音乐 ylgc yuleguangchang entertainment")
    ] + SettingsSection.allCases.map { Self(.settings, $0.searchAliases, settings: $0) }

    static func results(for query: String, recentTools: [SkillID]) -> [Self] {
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace)
        if terms.isEmpty {
            let recent = recentTools.compactMap { tool in index.first { $0.section.skill == tool } }
            return recent + index.filter { !recent.contains($0) }
        }
        let matches = index.filter { item in
            let text = "\(item.category) \(item.title) \(item.keywords)".lowercased()
            return terms.allSatisfy { text.contains($0) }
        }
        return matches.sorted { $0.title.lowercased().hasPrefix(terms[0]) && !$1.title.lowercased().hasPrefix(terms[0]) }
    }
}

extension SettingsSection {
    static func matching(_ query: String) -> [Self] {
        QuickDestination.results(for: query, recentTools: []).compactMap(\.settings)
    }

    var searchAliases: String {
        switch self {
        case .general: "通知 开机自启 窗口拖拽布局 截图翻译语言包 新手引导 cg changgui general settings"
        case .appearance: "主题 强调色 颜色 深色 浅色 wg waiguan theme"
        case .wallpaperSources: "壁纸来源 密钥 api bzy bizhiyuan wallhaven"
        case .desktopLabels: "桌面空间 桌面标签 编辑标签 桌面改名 mission control desktop labels"
        case .shortcuts: "热键 录屏 截图 屏幕录制 剪贴板 会议 窗口布局 kjj kuaijiejian shortcut"
        case .model: "ai api 密钥 接口 连接 会议 转写 mx moxing model"
        case .permissions: "麦克风 辅助功能 屏幕录制 录音 qx quanxian permissions"
        case .privacyCache: "剪贴板 自动记录 敏感内容 清理 缓存 隐私 ysyhc yinsi huancun cache"
        case .diagnostics: "导出日志 zd zhenduan diagnostics"
        case .about: "自动检测更新 版本 源码 github gy guanyu update about"
        }
    }
}

struct QuickNavigationView: View {
    let recentTools: [SkillID]
    let navigate: (QuickDestination) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var selection = 0

    var body: some View {
        let results = QuickDestination.results(for: query, recentTools: recentTools)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.jarvisAccent)
                TextField("搜索工具、页面或设置", text: $query)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit {
                        if results.indices.contains(selection) {
                            open(results[selection])
                        }
                    }
                    .onKeyPress(.downArrow) { move(1, count: results.count) }
                    .onKeyPress(.upArrow) { move(-1, count: results.count) }
                Button("退出") { dismiss() }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
            }
            .font(.system(size: 17))
            .padding(18)
            Divider()
            if results.isEmpty {
                ContentUnavailableView(
                    "没有找到匹配项",
                    systemImage: "magnifyingglass",
                    description: Text("试试“录屏”、“外观”或“kjj”")
                )
                .frame(maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                                row(item, selected: index == selection)
                                    .id(item.id)
                            }
                        }.padding(8)
                    }
                    .onChange(of: selection) { _, index in
                        if results.indices.contains(index) {
                            proxy.scrollTo(results[index].id)
                        }
                    }
                    .onChange(of: query) {
                        selection = 0
                        if let first = results.first {
                            proxy.scrollTo(first.id, anchor: .top)
                        }
                    }
                }
            }
            Divider()
            HStack {
                Text("↑ ↓  选择     ↩  前往     esc  关闭")
                Spacer()
                Text("\(results.count) 个结果")
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 18).frame(height: 34)
        }
        .frame(width: 480, height: 348)
        .onAppear { focused = true }
        .onChange(of: query) { selection = 0 }
    }

    private func row(_ item: QuickDestination, selected: Bool) -> some View {
        Button { open(item) } label: {
            HStack(spacing: 10) {
                Image(systemName: item.icon).frame(width: 22).foregroundStyle(Color.jarvisAccent)
                Text(item.title).font(JarvisTypography.control)
                Spacer()
                Text(item.category).font(.caption).foregroundStyle(.secondary)
                Image(systemName: "return").font(.caption).opacity(selected ? 1 : 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(Color.jarvisAccent.opacity(selected ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .jarvisHoverFeedback(in: RoundedRectangle(cornerRadius: 9), scale: 1)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func move(_ delta: Int, count: Int) -> KeyPress.Result {
        guard count > 0 else { return .handled }
        selection = (selection + count + delta) % count
        return .handled
    }

    private func open(_ item: QuickDestination) {
        dismiss()
        navigate(item)
    }
}
