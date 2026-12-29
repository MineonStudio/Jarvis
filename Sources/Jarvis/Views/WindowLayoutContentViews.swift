import SwiftUI

enum WindowLayoutDisplayMetrics {
    static let minimumContentWidth: CGFloat = 520
}

struct WindowLayoutView: View {
    @Environment(AppModel.self) private var app

    @State private var preview: WindowSnapPlacement = .halfLeft

    var body: some View {
        JarvisContentArea(
            leadingToolbar: {
                JarvisToolbarPlaceholder(id: "window-layout.placeholder")
            },
            trailingToolbar: {
                ToolbarItem(placement: .automatic) { EmptyView() }
            },
            content: {
                ScrollView {
                    VStack(alignment: .leading, spacing: JarvisSpacing.sectionGap) {
                        JarvisCard {
                            VStack(alignment: .leading, spacing: JarvisSpacing.groupGap) {
                                SettingsCardHeader(title: "窗口布局", systemImage: "rectangle.3.group")
                                Text("点选下方区域预览分屏效果，不会移动实际窗口。")
                                    .font(JarvisTypography.body).foregroundStyle(.secondary)
                                HStack(spacing: 14) {
                                    ForEach(WindowSnapGroup.allCases, id: \.rawValue) { group in
                                        previewPanel(group)
                                    }
                                }
                                HStack {
                                    Label("预览 · \(preview.title)", systemImage: "macwindow")
                                        .font(JarvisTypography.controlEmphasis)
                                    Spacer()
                                    Button("打开布局面板 · \(app.windowLayoutShortcut.displayString)") {
                                        app.showWindowLayoutPicker()
                                    }
                                    .buttonStyle(JarvisPrimaryButtonStyle())
                                }
                                Text("在要调整的窗口内按 \(app.windowLayoutShortcut.displayString)，再点选布局区域。按 Esc 取消。")
                                    .font(JarvisTypography.secondary).foregroundStyle(.secondary)
                            }
                        }
                        WindowDragLayoutSettingsCard()
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.bottom, JarvisMetrics.pageInset)
                }
            }
        )
    }

    private func previewPanel(_ group: WindowSnapGroup) -> some View {
        GeometryReader { geometry in
            ForEach(group.placements, id: \.rawValue) { placement in
                let rect = placement.frame(in: CGRect(origin: .zero, size: geometry.size), gap: 4)
                let selected = placement == preview
                Button { preview = placement } label: {
                    Text(placement.title)
                        .font(JarvisTypography.captionEmphasis)
                        .foregroundStyle(selected ? Color.white : .primary)
                        .frame(width: rect.width, height: rect.height)
                        .background(selected ? Color.jarvisAccent : Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }
                .buttonStyle(JarvisPressButtonStyle())
                .jarvisHoverFeedback(in: RoundedRectangle(cornerRadius: 8), scale: 1)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .offset(x: rect.minX, y: geometry.size.height - rect.maxY)
            }
        }
        .aspectRatio(1.65, contentMode: .fit)
        .padding(6)
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.primary.opacity(0.14)))
    }
}
