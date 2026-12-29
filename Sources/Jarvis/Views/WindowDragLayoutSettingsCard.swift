import SwiftUI

struct WindowDragLayoutToggle: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: JarvisSpacing.groupGap) {
            Toggle("窗口拖拽布局", isOn: Binding(
                get: { app.windowDragLayoutEnabled },
                set: { app.updateWindowDragLayoutEnabled($0) }
            ))
            .font(SettingsTypography.itemTitle)
            .jarvisSwitchAccent()
        }
    }
}

struct WindowDragLayoutSettingsCard: View {
    var body: some View {
        SettingsContentPanel { WindowDragLayoutToggle() }
    }
}
