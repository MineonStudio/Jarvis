import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

struct TransferConnectionPanel: View {
    @ObservedObject var store: ShareStore
    @State private var useIP = false
    @State private var copyFeedback: UUID?

    private var displayedAddress: String {
        useIP ? store.directAddress : store.address
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let wide = width >= 870
            let gap: CGFloat = wide ? min(46, max(14, (width - 800) * 0.09)) : 15
            HStack(spacing: gap) {
                TransferQRCode(address: store.running && !displayedAddress.isEmpty ? displayedAddress : nil)
                    .equatable()
                    .frame(width: wide ? 144 : 124, height: wide ? 144 : 124)
                if store.running, store.address.isEmpty {
                    Text(store.directAddress.isEmpty ? "等待局域网连接…" : "正在注册本地域名…")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if store.running {
                    connectionInfo(width: width, wide: wide, gap: gap)
                } else {
                    waitingContent
                }
                separator
                sharingStatus
                    .frame(width: wide ? width * 0.22 : min(220, width * 0.3), alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .task(id: copyFeedback) {
            guard copyFeedback != nil else { return }
            do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
            copyFeedback = nil
        }
        .onChange(of: displayedAddress) { _, _ in copyFeedback = nil }
        .onChange(of: store.running) { _, _ in useIP = false }
    }

    private var waitingContent: some View {
        VStack(alignment: .leading, spacing: JarvisSpacing.itemGap) {
            Text("扫码连接").font(.system(size: 17, weight: .semibold))
            if store.needsCodeRepair {
                TransferCodeEditor(store: store)
            }
            if store.errorMessage.isEmpty {
                Text("启动共享后，在同一局域网内扫码连接。").foregroundStyle(.secondary)
            } else {
                Text(store.errorMessage).font(.caption).foregroundStyle(.red).lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func connectionInfo(width: CGFloat, wide: Bool, gap: CGFloat) -> some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: gap)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 12) {
                addressMenu
                ViewThatFits(in: .horizontal) {
                    Text(displayedAddress)
                        .font(.system(size: wide ? 14 : 12, design: .monospaced))
                        .fixedSize()
                    Text(displayedAddress)
                        .font(.system(size: wide ? 12 : 11, design: .monospaced))
                        .lineLimit(3)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .textSelection(.enabled)
                .contextMenu {
                    Button(copyFeedback == nil ? "复制链接" : "已复制 ✓") { copyLink(displayedAddress) }
                    if store.address != store.directAddress {
                        Button(useIP ? "复制本地域名链接" : "复制 IP 链接") {
                            copyLink(useIP ? store.address : store.directAddress)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if wide {
                separator
            }
            VStack(alignment: .leading, spacing: 10) {
                if wide {
                    Text(store.usesTemporaryCode ? "临时连接码" : "连接码")
                        .font(.system(size: 15, weight: .semibold))
                }
                TransferCodeEditor(store: store, prominent: wide)
            }
            .frame(width: wide ? max(178, width * 0.17) : nil, alignment: .leading)
        }
    }

    @ViewBuilder
    private var addressMenu: some View {
        if store.address == store.directAddress {
            Text("扫码连接 · IP").font(.system(size: 17, weight: .semibold))
            if let issue = store.domainIssue {
                Text(issue).font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Menu {
                Picker("连接地址", selection: $useIP) {
                    Text("本地域名").tag(false)
                    Text("IP 地址").tag(true)
                }
                .pickerStyle(.inline)
            } label: {
                Text(useIP ? "扫码连接 · IP" : "扫码连接")
                    .font(.system(size: 17, weight: .semibold))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("切换二维码和地址。无法解析本地域名时可使用 IP 地址。")
        }
    }

    private var separator: some View {
        Divider().frame(height: 100)
    }

    private func copyLink(_ address: String) {
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(address, forType: .string) {
            copyFeedback = UUID()
        }
    }

    private var sharingStatus: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(store.running ? Color.green : .secondary).frame(width: 8, height: 8)
                Text(store.running ? "共享中" : "共享未启动")
                    .foregroundStyle(Color.primary)
                    .font(.system(size: 15, weight: .semibold))
            }
            Label("已连接 \(store.connectedDevices.count) 台设备", systemImage: "laptopcomputer.and.iphone")
                .frame(height: 24)
            if store.running {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Label(uptime(at: context.date), systemImage: "clock")
                        .monospacedDigit()
                        .accessibilityLabel("运行时长 " + uptime(at: context.date))
                }
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(.secondary)
    }

    private func uptime(at now: Date) -> String {
        guard let started = store.startedAt else { return "—" }
        let seconds = max(0, Int(now.timeIntervalSince(started)))
        return String(format: "%02d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
    }
}

private struct TransferQRCode: View, Equatable {
    let address: String?

    var body: some View {
        if let address, let image = qrImage(address) {
            Image(nsImage: image)
                .interpolation(.none)
                .resizable()
                .aspectRatio(1, contentMode: .fit)
                .frame(maxHeight: .infinity)
                .layoutPriority(1)
                .padding(JarvisSpacing.controlGap)
                .background(.white, in: RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel("连接二维码")
        } else {
            Image(systemName: "qrcode")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
                .accessibilityHidden(true)
        }
    }

    private func qrImage(_ content: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(content.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let transformed = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let context = CIContext()
        guard let cg = context.createCGImage(transformed, from: transformed.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}
