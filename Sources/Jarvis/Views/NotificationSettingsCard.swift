import SwiftUI

struct NotificationSettingsToggle: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: JarvisSpacing.groupGap) {
            Toggle("允许通知", isOn: Binding(
                get: { app.notifications.preferences.enabled },
                set: { app.notifications.setEnabled($0) }
            ))
            .font(SettingsTypography.itemTitle)
            .jarvisSwitchAccent()
        }
        .task {
            await app.notifications.refreshAuthorization()
            guard app.notifications.preferences.enabled else { return }
            _ = await app.notifications.ensureAuthorization()
        }
    }
}
