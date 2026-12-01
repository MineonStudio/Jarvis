import Foundation

enum JarvisNotificationGate: Equatable, Sendable {
    case deliver
    case skip
    case requestAuthorization
}

enum JarvisNotificationRoute: Equatable, Sendable {
    case home
    case meeting(UUID)
    case screenRecording(UUID)
    case fileTransfer
    case meetingModels
    case appUpdate

    var userInfo: [String: String] {
        switch self {
        case .home:
            ["kind": "home"]
        case let .meeting(id):
            ["kind": "meeting", "id": id.uuidString]
        case let .screenRecording(id):
            ["kind": "screenRecording", "id": id.uuidString]
        case .fileTransfer:
            ["kind": "fileTransfer"]
        case .meetingModels:
            ["kind": "meetingModels"]
        case .appUpdate:
            ["kind": "appUpdate"]
        }
    }

    init?(userInfo: [AnyHashable: Any]) {
        guard let kind = userInfo["kind"] as? String else { return nil }
        switch kind {
        case "home":
            self = .home
        case "meeting":
            guard let id = Self.identifier(in: userInfo) else { return nil }
            self = .meeting(id)
        case "screenRecording":
            guard let id = Self.identifier(in: userInfo) else { return nil }
            self = .screenRecording(id)
        case "fileTransfer":
            self = .fileTransfer
        case "meetingModels":
            self = .meetingModels
        case "appUpdate":
            self = .appUpdate
        default:
            return nil
        }
    }

    private static func identifier(in userInfo: [AnyHashable: Any]) -> UUID? {
        guard let raw = userInfo["id"] as? String else { return nil }
        return UUID(uuidString: raw)
    }
}

enum JarvisNotificationPolicy {
    static func gate(
        preferences: JarvisNotificationPreferences,
        authorization: JarvisNotificationAuthorization,
        mainWindowIsKey: Bool,
        ignoresFocus: Bool
    ) -> JarvisNotificationGate {
        guard preferences.enabled else { return .skip }
        if authorization == .notDetermined {
            return .requestAuthorization
        }
        if shouldStayQuiet(mainWindowIsKey: mainWindowIsKey, ignoresFocus: ignoresFocus) {
            return .skip
        }
        switch authorization {
        case .authorized:
            return .deliver
        case .denied:
            return .skip
        case .notDetermined:
            return .requestAuthorization
        }
    }

    private static func shouldStayQuiet(mainWindowIsKey: Bool, ignoresFocus: Bool) -> Bool {
        mainWindowIsKey && !ignoresFocus
    }
}
