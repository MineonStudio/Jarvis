import AppKit
import JarvisDesignSystem
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

enum TransferListMetrics {
    static let thumbnail: CGFloat = 40
}

@MainActor
public struct TransferRow: View {
    public let transfer: Transfer
    public let canResend: Bool
    public let onCancel: () -> Void
    public let onOpen: () -> Void
    public let onResend: () -> Void
    public let onCopy: () -> Bool
    public let onDelete: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let highlighted: Bool
    @State private var copied = false
    @State private var fileUnavailable = false
    @State private var viewingText = false
    @State private var viewingFile: URL?
    @State private var preview: TransferPreview?
    @State private var previewFailed = false

    public init(
        transfer: Transfer,
        canResend: Bool,
        highlighted: Bool = false,
        onCancel: @escaping () -> Void,
        onOpen: @escaping () -> Void,
        onResend: @escaping () -> Void,
        onCopy: @escaping () -> Bool,
        onDelete: @escaping () -> Void
    ) {
        self.transfer = transfer
        self.canResend = canResend
        self.highlighted = highlighted
        self.onCancel = onCancel
        self.onOpen = onOpen
        self.onResend = onResend
        self.onCopy = onCopy
        self.onDelete = onDelete
    }

    private var statusColor: Color {
        if resourceMissing {
            return .orange
        }
        switch transfer.status {
        case .completed: return .green
        case .failed: return .red
        case .cancelled: return .secondary
        case .pending, .accepted: return .secondary
        case .active: return .accentColor
        }
    }

    private var resourceMissing: Bool {
        !transfer.isText && (transfer.resourceURL == nil ? transfer.status == .completed : fileUnavailable)
    }

    private func checkFile() {
        guard !transfer.isText else { return }
        fileUnavailable = transfer.resourceURL != nil && transfer.availableFile == nil
        if fileUnavailable {
            preview = nil
            viewingFile = nil
        }
    }

    private func viewFile() {
        checkFile()
        viewingFile = transfer.previewURL
    }

    private var hasFile: Bool {
        transfer.resourceURL != nil && !resourceMissing
    }

    private var canCopy: Bool {
        transfer.isText || hasFile
    }

    private var statusText: String {
        transfer.status == .cancelled ? "已取消" : (resourceMissing ? "文件已失效" : transfer.status.rawValue)
    }

    private var sent: Bool {
        transfer.direction == .download
    }

    private var title: String {
        if let text = transfer.textContent {
            return text
        }
        if let position = transfer.batchPosition {
            return "\(position) · \(transfer.name)"
        }
        return transfer.name
    }

    private var link: URL? {
        guard let text = transfer.textContent, text.utf8.count < 8192,
              let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["https", "http"].contains(url.scheme?.lowercased()), url.host != nil else { return nil }
        return url
    }

    private var sizeText: String {
        if transfer.status == .active {
            return "\(TransferByteCount.string(from: transfer.done)) / \(TransferByteCount.string(from: transfer.total))"
        }
        return TransferByteCount.string(from: transfer.total)
    }

    private var standalone: Bool {
        !transfer.isText && !transfer.isInProgress &&
            (transfer.previewKind != nil || resourceMissing || transfer.status != .completed)
    }

    public var body: some View {
        let radius: CGFloat = transfer.isText ? 17 : 14
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: radius, bottomLeadingRadius: sent ? radius : 5,
            bottomTrailingRadius: sent ? 5 : radius, topTrailingRadius: radius
        )
        Group {
            if standalone {
                attachment
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(highlighted ? Color.accentColor : .clear, lineWidth: 2.5))
            } else {
                bubble
                    .background {
                        shape.fill(scheme == .dark ? Color(white: 0.21) : .white)
                        if sent {
                            shape.fill(Color.accentColor.opacity(scheme == .dark ? 0.35 : 0.18))
                        }
                    }
                    .overlay(shape.strokeBorder(highlighted ? Color.accentColor : Color.primary.opacity(0.045), lineWidth: highlighted ? 2.5 : 1))
            }
        }
        .shadow(color: highlighted ? Color.accentColor.opacity(0.34) : .black.opacity(0.025), radius: highlighted ? 6 : 2, y: 1)
        .scaleEffect(highlighted && !reduceMotion ? 1.04 : 1, anchor: sent ? .trailing : .leading)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: highlighted)
        .contentShape(Rectangle())
        .contextMenu { contextActions }
        .quickLookPreview($viewingFile)
        .task(id: PreviewKey(url: transfer.resourceURL, status: transfer.status, missing: fileUnavailable)) {
            preview = nil
            previewFailed = false
            guard let url = transfer.previewURL, let kind = transfer.previewKind else { return }
            let result = await Task.detached(priority: .utility) { await TransferPreview.load(url, kind: kind) }.value
            guard !Task.isCancelled else { return }
            preview = result
            previewFailed = result == nil
        }
        .frame(maxWidth: 480, alignment: sent ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: sent ? .trailing : .leading)
        .onChange(of: transfer.resourceURL, initial: true) { checkFile() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in checkFile() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(transfer.direction.rawValue)，\(statusText)")
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.6))
            copied = false
        }
    }

    private struct PreviewKey: Equatable {
        let url: URL?
        let status: TransferStatus
        let missing: Bool
    }

    @ViewBuilder
    private var bubble: some View {
        if transfer.isText {
            message
                .padding(.horizontal, JarvisSpacing.itemGap)
                .padding(.vertical, JarvisSpacing.controlGap)
        } else {
            HStack(spacing: JarvisSpacing.itemGap) {
                Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: (transfer.name as NSString).pathExtension) ?? .data))
                    .resizable().frame(width: TransferListMetrics.thumbnail, height: TransferListMetrics.thumbnail)
                    .accessibilityHidden(true)
                message
            }
            .padding(JarvisSpacing.itemGap)
        }
    }

    private var messageTitle: some View {
        Text(title)
            .font(.system(size: 14, weight: transfer.isText ? .regular : .medium))
            .foregroundStyle(link == nil ? Color.primary : Color.blue)
            .multilineTextAlignment(.leading)
            .lineLimit(transfer.isText ? 6 : 2)
            .truncationMode(transfer.isText ? .tail : .middle)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var message: some View {
        Group {
            if transfer.isText, transfer.status == .completed, !copied, title.utf8.count < 512, !title.contains(where: \.isNewline) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .lastTextBaseline, spacing: 9) {
                        messageTitle.fixedSize()
                        messageTime
                    }
                    stackedMessage
                }
            } else {
                stackedMessage
            }
        }
        .help([transfer.targetDeviceIP, transfer.isText ? nil : transfer.name, transfer.detail, "右键查看更多操作"]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
        .popover(isPresented: $viewingText) {
            VStack(alignment: .leading, spacing: JarvisSpacing.itemGap) {
                ScrollView {
                    Text(transfer.textContent ?? "").textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 240)
            }
            .padding(JarvisSpacing.panelInset)
            .frame(width: 360)
        }
    }

    private var stackedMessage: some View {
        Grid(alignment: .leading, verticalSpacing: JarvisSpacing.textGap) {
            messageTitle.gridCellColumns(2)
            GridRow(alignment: .bottom) {
                metadata
                messageTime.gridColumnAlignment(.trailing)
            }
            if transfer.status == .active {
                ProgressView(value: transfer.fraction).tint(.accentColor).frame(width: 186).gridCellColumns(2)
            }
        }
    }

    @ViewBuilder
    private var messageTime: some View {
        if let date = transfer.createdAt {
            Text(TransferChatTime.clock(date))
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
        }
    }

    private var metadata: some View {
        HStack(spacing: JarvisSpacing.iconGap) {
            if copied {
                Text("已复制").foregroundStyle(.green)
            } else if transfer.status == .active {
                Text("\(Int(transfer.fraction * 100))%")
                Text(sizeText)
                if transfer.bytesPerSecond.isFinite, transfer.bytesPerSecond > 0 {
                    Text("\(TransferByteCount.string(from: Int64(min(transfer.bytesPerSecond, 1e15))))/s")
                }
            } else if transfer.status != .completed || resourceMissing {
                Text(statusText).foregroundStyle(statusColor)
                if transfer.status == .failed, !transfer.detail.isEmpty {
                    Text(transfer.detail).lineLimit(1)
                }
            } else if !transfer.isText {
                Text(sizeText)
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }
}

extension TransferRow {
    @ViewBuilder
    private var contextActions: some View {
        if transfer.isInProgress {
            Button("取消传输", action: onCancel)
        } else {
            if hasFile, let url = transfer.resourceURL {
                if transfer.previewURL != nil {
                    Button("预览", action: viewFile)
                }
                Button("打开", action: onOpen)
                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            if transfer.isText {
                Button("查看全文") { viewingText = true }
                if let link {
                    Link("打开链接", destination: link)
                }
            }
            if canCopy {
                Button("复制", action: copyFile)
                Button("重新发送", action: onResend).disabled(!canResend)
            }
            Divider()
            Button("删除…", role: .destructive, action: onDelete)
        }
    }

    private func copyFile() {
        guard canCopy, onCopy() else { return }
        copied = true
    }
}

extension TransferRow {
    private var mediaCaption: String? {
        copied ? "已复制" : transfer.createdAt.map { TransferChatTime.clock($0) }
    }

    private var attachment: some View {
        let kind = transfer.previewKind
        let isMedia = kind == .image || kind == .video
        return VStack(alignment: sent ? .trailing : .leading, spacing: JarvisSpacing.iconGap) {
            attachmentContent
                .overlay(alignment: .bottomTrailing) {
                    if isMedia, let caption = mediaCaption {
                        Text(caption)
                            .font(.system(size: 11, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.54), in: Capsule())
                            .padding(6)
                            .allowsHitTesting(false)
                    }
                }
            if !isMedia {
                HStack(spacing: JarvisSpacing.iconGap) {
                    Text(title).lineLimit(1).truncationMode(.middle).font(.system(size: 12, weight: .medium))
                    if previewFailed, !resourceMissing {
                        Text("无法预览").font(.caption)
                    } else {
                        metadata.layoutPriority(1)
                    }
                    messageTime
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: 240, alignment: sent ? .trailing : .leading)
            }
        }
        .help(transfer.name)
    }

    @ViewBuilder
    private var attachmentContent: some View {
        if transfer.status != .completed || resourceMissing || previewFailed {
            placeholder
        } else if let preview {
            Button(action: viewFile) {
                inlineContent(preview).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看 " + transfer.name)
        } else {
            ProgressView().controlSize(.small).frame(width: 174, height: 110)
        }
    }

    private var placeholder: some View {
        VStack(spacing: 6) {
            Image(systemName: "photo.badge.exclamationmark")
                .font(.system(size: 29, weight: .light))
            if transfer.previewKind == .image || transfer.previewKind == .video {
                Text(previewFailed && !resourceMissing ? "无法预览" : statusText).font(.caption)
            }
        }
        .foregroundStyle(.secondary)
        .frame(width: 174, height: 110)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityLabel(transfer.name + "，无可用预览")
    }

    @ViewBuilder
    private func inlineContent(_ preview: TransferPreview) -> some View {
        switch preview {
        case let .picture(image):
            let ratio = CGFloat(image.width) / CGFloat(image.height)
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .frame(width: min(240, 180 * ratio), height: min(180, 240 / ratio))
                .frame(minWidth: 62, minHeight: 44)
                .background(Color.primary.opacity(0.055))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    if transfer.previewKind == .video {
                        Image(systemName: "play.fill").foregroundStyle(.white)
                            .padding(12).background(.black.opacity(0.52), in: Circle())
                    }
                }
        case let .excerpt(text):
            Text(text).font(.system(size: 12, design: .monospaced)).lineLimit(6)
                .multilineTextAlignment(.leading)
                .frame(width: 216, alignment: .leading)
                .padding(JarvisSpacing.itemGap)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        case let .audio(duration):
            HStack {
                Image(systemName: "play.circle.fill").font(.title)
                Image(systemName: "waveform").font(.title)
                Text(duration).monospacedDigit()
            }
            .padding(.vertical, JarvisSpacing.controlGap)
        }
    }
}
