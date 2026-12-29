import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct HomeSystemOverviewCard: View {
    let monitor: HomeSystemMonitor
    let height: CGFloat
    @State private var deviceImage: NSImage?

    var body: some View {
        HomeDashboardCard(title: "系统概览", symbol: "desktopcomputer", contentSpacing: 10, contentPadding: 14) {
            let spacious = height >= 368
            let layout = spacious ? AnyLayout(VStackLayout(spacing: 5)) : AnyLayout(HStackLayout(spacing: 12))
            VStack(spacing: spacious ? 20 : 12) {
                layout {
                    Group {
                        if let deviceImage {
                            Image(nsImage: deviceImage).resizable().interpolation(.high).scaledToFit()
                        } else {
                            Image(systemName: "desktopcomputer").resizable().scaledToFit().foregroundStyle(Color.jarvisAccent)
                        }
                    }.frame(width: spacious ? 162 : 86, height: spacious ? min(144, height - 270) : 76).accessibilityHidden(true)
                    VStack(alignment: spacious ? .center : .leading, spacing: 5) {
                        Text(monitor.deviceName).font(.system(size: spacious ? 16 : 13, weight: .semibold)).lineLimit(2)
                        Text(monitor.macInfo.modelName).font(.system(size: 11)).foregroundStyle(.secondary)
                        Text(monitor.macInfo.modelYear ?? "年份待识别")
                            .font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: spacious ? .center : .leading)
                }
                .frame(maxWidth: .infinity, alignment: .center)

                if spacious {
                    Divider()
                }
                VStack(spacing: spacious ? 12 : 8) {
                    info("芯片", value: monitor.macInfo.chip)
                    info("内存", value: monitor.macInfo.memory)
                    info("存储", value: storage)
                    info("系统", value: monitor.macInfo.systemVersion)
                }
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, spacious ? 10 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .task(id: monitor.macInfo.modelIdentifier) {
            let types = UTType.types(
                tag: monitor.macInfo.modelIdentifier,
                tagClass: UTTagClass(rawValue: "com.apple.device-model-code"), conformingTo: nil
            )
            if let type = types.first {
                deviceImage = NSWorkspace.shared.icon(for: type)
            } else {
                deviceImage = NSImage(systemSymbolName: "desktopcomputer", accessibilityDescription: nil)
            }
        }
    }

    private var storage: String {
        guard let bytes = monitor.macInfo.storageBytes else { return "—" }
        let capacity = ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
        return monitor.macInfo.storageMedium?.lowercased() == "ssd" ? "\(capacity) SSD" : capacity
    }

    private func info(_ label: String, value: String) -> some View {
        HStack(spacing: 12) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.8)
                .multilineTextAlignment(.trailing)
        }
        .font(.system(size: height > 340 ? 12 : 11))
        .frame(maxWidth: .infinity)
    }
}
