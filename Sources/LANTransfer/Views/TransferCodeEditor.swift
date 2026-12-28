import SwiftUI

struct TransferCodeEditor: View {
    @ObservedObject var store: ShareStore
    var prominent = false
    @State private var editing = false
    @State private var draft = ""
    @State private var selection: TextSelection?
    @State private var failure = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: JarvisSpacing.iconGap) {
            if editing {
                editor
            } else {
                display
            }
        }
        .font(.system(size: 14, weight: .semibold, design: .monospaced))
        .foregroundStyle(Color.accentColor)
        .buttonStyle(.plain)
        .fixedSize()
        .alert("无法保存连接码", isPresented: Binding(
            get: { !failure.isEmpty },
            set: {
                if !$0 {
                    failure = ""
                }
            }
        )) {
            Button("好") { focused = editing }
        } message: {
            Text(failure)
        }
    }

    private var display: some View {
        Button {
            draft = store.connectionCode
            editing = true
        } label: {
            HStack(spacing: JarvisSpacing.iconGap) {
                if !prominent {
                    Text(store.needsCodeRepair ? "设置连接码" : (store.usesTemporaryCode ? "临时码" : "连接码"))
                }
                if !store.needsCodeRepair {
                    Text(store.connectionCode)
                        .font(.system(size: prominent ? 29 : 16, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .tracking(prominent ? 3 : 1)
                        .accessibilityLabel(store.connectionCode.map(String.init).joined(separator: " "))
                }
                Image(systemName: "pencil").font(prominent ? .body : .caption)
            }
            .contentShape(Rectangle())
        }
        .help("点击编辑 6 位连接码，保存后立即生效")
        .accessibilityHint("编辑连接码")
        .contextMenu {
            if store.running {
                Button("复制连接码") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(store.connectionCode, forType: .string)
                }
                if store.usesTemporaryCode {
                    Button("固定当前连接码") { save(store.connectionCode) }
                } else {
                    Button("改为每次共享时随机生成") { save(nil) }
                }
            }
        }
    }

    @ViewBuilder
    private var editor: some View {
        TextField("6 位数字", text: $draft, selection: $selection)
            .textFieldStyle(.plain)
            .font(.system(size: prominent ? 22 : 14, weight: .semibold, design: .monospaced))
            .frame(width: prominent ? 106 : 70)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
            .overlay {
                if !TransferCodeStore.isValid(draft) {
                    RoundedRectangle(cornerRadius: 5).stroke(.red)
                }
            }
            .focused($focused)
            .accessibilityLabel("6 位连接码")
            .onAppear {
                focused = true
                selection = TextSelection(range: draft.startIndex ..< draft.endIndex)
            }
            .onSubmit { save(draft) }
            .onExitCommand { editing = false }
        Button { save(draft) } label: {
            Label("保存连接码", systemImage: "checkmark.circle.fill").labelStyle(.iconOnly)
        }
        .help("保存为长期连接码（回车）")
        .disabled(!TransferCodeStore.isValid(draft))
        Button { editing = false } label: {
            Label("取消编辑", systemImage: "xmark.circle").labelStyle(.iconOnly)
        }
        .foregroundStyle(.secondary)
        .help("取消（Esc）")
    }

    private func save(_ code: String?) {
        do {
            try store.saveConnectionCode(code)
            editing = false
        } catch {
            failure = error.localizedDescription
        }
    }
}
