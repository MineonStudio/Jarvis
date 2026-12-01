import Foundation

struct JarvisHolidayReminder: Equatable, Sendable {
    var key: String
    var title: String
    var body: String
}

struct JarvisHolidayReminderRequest: Sendable {
    var days: [String: ChinaHolidayDay]
    var now: Date
    var calendar: Calendar
    var hour: Int
    var minute: Int
    var delivered: Set<String>
}

/// Reminds only for explicit subscribed rest and work days. Festival names and
/// weekends without a 休/班 mark stay quiet, and a rest run notifies once at its start.
enum JarvisHolidayReminderPlan {
    static func due(_ request: JarvisHolidayReminderRequest) -> [JarvisHolidayReminder] {
        let today = request.calendar.startOfDay(for: request.now)
        guard let tomorrow = request.calendar.date(byAdding: .day, value: 1, to: today) else { return [] }
        return [today, tomorrow].compactMap { date in
            reminder(on: date, today: today, request: request)
        }
    }

    private static func reminder(
        on date: Date,
        today: Date,
        request: JarvisHolidayReminderRequest
    ) -> JarvisHolidayReminder? {
        let key = ChinaHolidayCalendar.key(for: date, calendar: request.calendar)
        guard let day = request.days[key] else { return nil }
        guard contains(request.now, eventDay: date, request: request) else { return nil }
        let when = request.calendar.isDate(date, inSameDayAs: today) ? "今天" : "明天"
        switch day.kind {
        case .work:
            return workReminder(key: key, when: when, name: day.name, delivered: request.delivered)
        case .rest:
            return restReminder(on: date, key: key, when: when, name: day.name, request: request)
        case .festival:
            return nil
        }
    }

    private static func workReminder(
        key: String,
        when: String,
        name: String,
        delivered: Set<String>
    ) -> JarvisHolidayReminder? {
        let identifier = "\(key)-work"
        guard !delivered.contains(identifier) else { return nil }
        return JarvisHolidayReminder(key: identifier, title: "调休", body: "\(when)补班：\(name)·班")
    }

    private static func restReminder(
        on date: Date,
        key: String,
        when: String,
        name: String,
        request: JarvisHolidayReminderRequest
    ) -> JarvisHolidayReminder? {
        guard isRestStart(date, request: request) else { return nil }
        let length = restLength(from: date, request: request)
        guard length > 0 else { return nil }
        let identifier = "\(key)-rest"
        guard !request.delivered.contains(identifier) else { return nil }
        let body = length == 1 ? "\(when)\(name)放假" : "\(when)起\(name)放假，共 \(length) 天"
        return JarvisHolidayReminder(key: identifier, title: "节假日", body: body)
    }

    private static func contains(
        _ now: Date,
        eventDay: Date,
        request: JarvisHolidayReminderRequest
    ) -> Bool {
        let calendar = request.calendar
        guard let previous = calendar.date(byAdding: .day, value: -1, to: eventDay),
              let scheduled = calendar.date(
                  bySettingHour: request.hour,
                  minute: request.minute,
                  second: 0,
                  of: previous
              ),
              let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: eventDay))
        else { return false }
        return now >= scheduled && now < end
    }

    private static func isRestStart(_ date: Date, request: JarvisHolidayReminderRequest) -> Bool {
        guard let previous = request.calendar.date(byAdding: .day, value: -1, to: date) else { return true }
        let key = ChinaHolidayCalendar.key(for: previous, calendar: request.calendar)
        return request.days[key]?.kind != .rest
    }

    private static func restLength(from date: Date, request: JarvisHolidayReminderRequest) -> Int {
        var count = 0
        var cursor = date
        while count < 40 {
            let key = ChinaHolidayCalendar.key(for: cursor, calendar: request.calendar)
            guard request.days[key]?.kind == .rest else { break }
            count += 1
            guard let next = request.calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return count
    }
}
