import Foundation

enum JarvisNotificationAuthorization: String, Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
}

struct JarvisNotificationPreferences: Equatable, Codable, Sendable {
    var enabled = true

    static let storageKey = "jarvis.notifications.preferences"
    static let deliveredHolidayKey = "jarvis.notifications.holidayDelivered"
    static let holidayHour = 20
    static let holidayMinute = 0

    static var `default`: Self {
        Self()
    }

    static func load(from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(Self.self, from: data)
        else { return .default }
        return decoded
    }

    func save(to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
