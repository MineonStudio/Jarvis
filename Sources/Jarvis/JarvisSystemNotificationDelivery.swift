import Foundation
import UserNotifications

@MainActor
protocol JarvisNotificationDelivering: AnyObject {
    func authorizationStatus() async -> JarvisNotificationAuthorization
    func requestAuthorization() async -> Bool
    func deliver(
        identifier: String,
        title: String,
        body: String,
        sound: Bool,
        route: JarvisNotificationRoute
    ) async -> Bool
}

@MainActor
final class JarvisSystemNotificationDelivery: NSObject, JarvisNotificationDelivering, UNUserNotificationCenterDelegate {
    var onOpen: ((JarvisNotificationRoute) -> Void)?

    func install() {
        UNUserNotificationCenter.current().delegate = self
    }

    func authorizationStatus() async -> JarvisNotificationAuthorization {
        guard !JarvisNotificationRuntime.suppressesSystemPrompts else { return .denied }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return .authorized
        case .denied:
            return .denied
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .denied
        }
    }

    func requestAuthorization() async -> Bool {
        guard !JarvisNotificationRuntime.suppressesSystemPrompts else { return false }
        let granted = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        return granted == true
    }

    func deliver(
        identifier: String,
        title: String,
        body: String,
        sound: Bool,
        route: JarvisNotificationRoute
    ) async -> Bool {
        guard !JarvisNotificationRuntime.suppressesSystemPrompts else { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = sound ? .default : nil
        content.userInfo = route.userInfo
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
            return true
        } catch {
            return false
        }
    }

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent _: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let route = JarvisNotificationRoute(userInfo: response.notification.request.content.userInfo)
        completionHandler()
        guard let route else { return }
        Task { @MainActor in
            self.onOpen?(route)
        }
    }
}

enum JarvisNotificationRuntime {
    static var suppressesSystemPrompts: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["XCTestConfigurationFilePath"] != nil
            || environment["JARVIS_DISABLE_NOTIFICATIONS"] == "1"
    }
}
