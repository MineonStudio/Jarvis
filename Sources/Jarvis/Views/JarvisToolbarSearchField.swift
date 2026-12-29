import SwiftUI

/// Shared toolbar search field used by clipboard, wallpaper, and meetings.
///
/// Height comes from the native toolbar item surface, not a custom 32-point
/// glass capsule. Hiding that surface and drawing our own glass made the
/// field shorter than adjacent toolbar controls.
struct JarvisToolbarSearchField: View {
    @Binding var text: String
    var placeholder: String
    var help: String?
    var accessibilityTitle: String?
    var focusesOnAppear = false
    var onSubmit: (() -> Void)?
    var onClear: (() -> Void)?
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: JarvisSpacing.iconGap) {
            Button {
                isFocused = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: JarvisToolbarMetrics.iconSize, weight: .medium))
                    .foregroundStyle(isFocused ? Color.jarvisAccent : Color.jarvisTextSecondary)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("f", modifiers: .command)
            .accessibilityLabel("聚焦搜索")
            .help(help ?? "搜索 (⌘F)")

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .accessibilityLabel(accessibilityTitle ?? placeholder)
                .font(JarvisTypography.control)
                .controlSize(.regular)
                .focused($isFocused)
                .onExitCommand {
                    if text.isEmpty {
                        isFocused = false
                    } else {
                        clear()
                    }
                }
                .onSubmit {
                    onSubmit?()
                }

            if !text.isEmpty {
                Button(action: clear) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: JarvisToolbarMetrics.iconSize, weight: .semibold))
                        .frame(
                            width: JarvisToolbarMetrics.iconSize,
                            height: JarvisToolbarMetrics.iconSize
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
                .help("清除搜索 (Esc)")
                .foregroundStyle(Color.jarvisTextSecondary)
            }
        }
        .padding(.horizontal, JarvisSpacing.rowInset)
        .frame(minWidth: 144, idealWidth: JarvisToolbarMetrics.searchFieldWidth, maxWidth: JarvisToolbarMetrics.searchFieldWidth)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            isFocused = true
        }
        .onAppear {
            if focusesOnAppear {
                isFocused = true
            }
        }
    }

    private func clear() {
        if let onClear {
            onClear()
        } else {
            text = ""
        }
        isFocused = true
    }
}
