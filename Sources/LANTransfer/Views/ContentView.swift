import AppKit
import JarvisDesignSystem
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var store: ShareStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TransferConnectionPanel(store: store)
            .padding(JarvisSpacing.panelInset)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: store.running)
    }
}

struct TransferComposer: View {
    @ObservedObject var store: ShareStore
    @State private var textDraft = ""
    @FocusState private var isTextComposerFocused: Bool

    var body: some View {
        VStack(spacing: JarvisSpacing.textGap) {
            if let message = store.importMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(store.importHasErrors ? .red : .secondary)
                    .lineLimit(2)
            }
            HStack(spacing: JarvisSpacing.itemGap) {
                Button { store.chooseSharedFiles() } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 34, height: 34)
                        .background(Color.primary.opacity(0.065), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!store.canStartTask)
                .help("选择文件，可多选，最多 \(TransferBatchLimit.maximumCount) 个")
                .accessibilityLabel("选择文件")
                HStack(spacing: JarvisSpacing.controlGap) {
                    TextField(prompt, text: $textDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .focused($isTextComposerFocused)
                        .onSubmit(sendDraft)
                    if store.isImporting {
                        ProgressView().controlSize(.small)
                    }
                    Button(action: sendDraft) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Color.accentColor.opacity(canSend ? 1 : 0.36), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .help("发送文本")
                    .accessibilityLabel("发送文本")
                }
                .padding(.leading, JarvisSpacing.groupGap)
                .padding(.trailing, JarvisSpacing.iconGap)
                .frame(height: 42)
                .background(Color(nsColor: .controlBackgroundColor), in: Capsule())
                .overlay(Capsule().strokeBorder(isTextComposerFocused ? Color.accentColor.opacity(0.4) : Color.primary.opacity(0.09)))
            }
        }
    }

    private var canSend: Bool {
        store.canStartTask && !textDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var prompt: String {
        if !store.running {
            return "启动共享后即可发送"
        }
        if store.selectedDeviceIP == nil {
            return "等待设备连接"
        }
        return "输入文本或链接，或拖入文件"
    }

    private func sendDraft() {
        guard canSend else { return }
        store.sendText(textDraft)
        if textDraft.utf8.count <= 200_000 {
            textDraft = ""
        }
    }
}

struct TransferFileDrop: ViewModifier {
    @ObservedObject var store: ShareStore
    @State private var isDropTargeted = false

    private var dropHint: String {
        if !store.running {
            return "请先启动共享"
        }
        guard let device = store.selectedDeviceIP else { return "请先连接并选择设备" }
        return store.canStartTask ? "松开发送到 \(device)" : "请等待当前任务完成"
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if isDropTargeted {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16)
                            .fill(Color.accentColor.opacity(0.08))
                            .strokeBorder(.tint, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        Label(dropHint, systemImage: store.canStartTask ? "arrow.down.doc" : "info.circle")
                            .font(.headline)
                            .padding(.horizontal, 18).padding(.vertical, 10)
                            .background(.regularMaterial, in: Capsule())
                    }
                    .allowsHitTesting(false)
                }
            }
            .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
                let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
                guard store.canStartTask, !files.isEmpty, let target = store.selectedDeviceIP else { return false }
                Task {
                    var urls: [URL] = []
                    for provider in files {
                        if let url = await droppedFileURL(from: provider) {
                            urls.append(url)
                        }
                    }
                    if !urls.isEmpty, store.selectedDeviceIP == target, store.canStartTask {
                        store.importSharedFiles(urls)
                    }
                }
                return true
            }
    }

    private func droppedFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL? = if let fileURL = item as? URL {
                    fileURL
                } else if let data = item as? Data {
                    URL(dataRepresentation: data, relativeTo: nil)
                } else if let path = item as? String, path.hasPrefix("/") {
                    URL(fileURLWithPath: path)
                } else if let string = item as? String {
                    URL(string: string)
                } else {
                    nil
                }
                continuation.resume(returning: url?.isFileURL == true ? url : nil)
            }
        }
    }
}
