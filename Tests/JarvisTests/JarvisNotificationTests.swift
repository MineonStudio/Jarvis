import Foundation
@testable import Jarvis
import LANTransfer
import XCTest

final class JarvisNotificationTests: XCTestCase {
    func testPolicyHonorsEnabledFocusAndAuthorization() {
        let preferences = JarvisNotificationPreferences.default
        XCTAssertEqual(gate(preferences, .authorized, key: false, ignoresFocus: false), .deliver)
        XCTAssertEqual(gate(preferences, .authorized, key: true, ignoresFocus: false), .skip)
        XCTAssertEqual(gate(preferences, .authorized, key: true, ignoresFocus: true), .deliver)
        var disabled = preferences
        disabled.enabled = false
        XCTAssertEqual(gate(disabled, .authorized, key: false, ignoresFocus: false), .skip)
        XCTAssertEqual(gate(preferences, .denied, key: false, ignoresFocus: false), .skip)
        XCTAssertEqual(gate(preferences, .notDetermined, key: false, ignoresFocus: false), .requestAuthorization)
        XCTAssertEqual(gate(preferences, .notDetermined, key: true, ignoresFocus: false), .requestAuthorization)
    }

    func testPreferencesRoundTripKeepsOnlyTheEnabledSwitch() throws {
        let suite = "jarvis-notifications-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var preferences = JarvisNotificationPreferences.default
        preferences.enabled = false
        preferences.save(to: defaults)
        XCTAssertEqual(JarvisNotificationPreferences.load(from: defaults), preferences)

        let partial = Data(#"{"enabled":true,"onlyWhenInactive":false,"categories":{"meeting":false}}"#.utf8)
        defaults.set(partial, forKey: JarvisNotificationPreferences.storageKey)
        XCTAssertTrue(JarvisNotificationPreferences.load(from: defaults).enabled)
    }

    func testRoutesRoundTripThroughUserInfo() {
        let id = UUID()
        let routes: [JarvisNotificationRoute] = [
            .home, .meeting(id), .screenRecording(id), .fileTransfer, .meetingModels, .appUpdate
        ]
        for route in routes {
            XCTAssertEqual(JarvisNotificationRoute(userInfo: route.userInfo), route)
        }
        XCTAssertNil(JarvisNotificationRoute(userInfo: ["kind": "meeting"]))
        XCTAssertNil(JarvisNotificationRoute(userInfo: ["kind": "unknown"]))
    }

    private func gate(
        _ preferences: JarvisNotificationPreferences,
        _ authorization: JarvisNotificationAuthorization,
        key: Bool,
        ignoresFocus: Bool
    ) -> JarvisNotificationGate {
        JarvisNotificationPolicy.gate(
            preferences: preferences,
            authorization: authorization,
            mainWindowIsKey: key,
            ignoresFocus: ignoresFocus
        )
    }
}

final class JarvisHolidayReminderTests: XCTestCase {
    private let calendar = JarvisHolidayReminderTests.makeCalendar()

    func testReminderWaitsUntilThePreviousEvening() throws {
        let now = try date(2026, 9, 30, 19, 59)
        XCTAssertTrue(reminders(at: now).isEmpty)
        let work = try date(2026, 9, 26, 19, 59)
        XCTAssertTrue(reminders(at: work).isEmpty)
    }

    func testRestRunIsAnnouncedOnceWithTheFullLength() throws {
        let reminders = try reminders(at: date(2026, 9, 30, 20, 0))
        XCTAssertEqual(reminders, [
            JarvisHolidayReminder(key: "2026-10-01-rest", title: "节假日", body: "明天起国庆节放假，共 3 天")
        ])
    }

    func testSingleRestDayUsesTheShortCopy() throws {
        let reminders = try reminders(at: date(2025, 12, 31, 20, 0))
        XCTAssertEqual(reminders, [
            JarvisHolidayReminder(key: "2026-01-01-rest", title: "节假日", body: "明天元旦放假")
        ])
    }

    func testCatchUpOnTheEventDaySaysToday() throws {
        let reminders = try reminders(at: date(2026, 10, 1, 8, 0))
        XCTAssertEqual(reminders.map(\.body), ["今天起国庆节放假，共 3 天"])
        XCTAssertEqual(reminders.map(\.key), ["2026-10-01-rest"])
    }

    func testDeliveredReminderIsNotRepeated() throws {
        let reminders = try reminders(at: date(2026, 10, 1, 8, 0), delivered: ["2026-10-01-rest"])
        XCTAssertTrue(reminders.isEmpty)
    }

    func testContinuationRestDaysAndTheFollowingDayStayQuiet() throws {
        XCTAssertTrue(try reminders(at: date(2026, 10, 2, 0, 0)).isEmpty)
        XCTAssertTrue(try reminders(at: date(2026, 10, 2, 20, 0)).isEmpty)
    }

    func testEachWorkDayIsAnnounced() throws {
        let first = try reminders(at: date(2026, 9, 26, 20, 0))
        XCTAssertEqual(first, [
            JarvisHolidayReminder(key: "2026-09-27-work", title: "调休", body: "明天补班：国庆节·班")
        ])
        let second = try reminders(at: date(2026, 10, 9, 20, 0))
        XCTAssertEqual(second, [
            JarvisHolidayReminder(key: "2026-10-10-work", title: "调休", body: "明天补班：国庆节·班")
        ])
        let today = try reminders(at: date(2026, 9, 27, 9, 0))
        XCTAssertEqual(today.map(\.body), ["今天补班：国庆节·班"])
    }

    func testFestivalsAndUnmarkedDaysStayQuiet() throws {
        XCTAssertTrue(try reminders(at: date(2026, 3, 7, 20, 0)).isEmpty)
        XCTAssertTrue(try reminders(at: date(2026, 3, 8, 10, 0)).isEmpty)
        XCTAssertTrue(try reminders(at: date(2026, 10, 11, 20, 0)).isEmpty)
    }

    private func reminders(at now: Date, delivered: Set<String> = []) -> [JarvisHolidayReminder] {
        JarvisHolidayReminderPlan.due(
            JarvisHolidayReminderRequest(
                days: Self.subscribedDays,
                now: now,
                calendar: calendar,
                hour: 20,
                minute: 0,
                delivered: delivered
            )
        )
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
        try XCTUnwrap(
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))
        )
    }

    private static func makeCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600) ?? .gmt
        return calendar
    }

    private static let subscribedDays: [String: ChinaHolidayDay] = [
        "2026-01-01": ChinaHolidayDay(name: "元旦", kind: .rest),
        "2026-03-08": ChinaHolidayDay(name: "妇女节", kind: .festival),
        "2026-09-27": ChinaHolidayDay(name: "国庆节", kind: .work),
        "2026-10-01": ChinaHolidayDay(name: "国庆节", kind: .rest),
        "2026-10-02": ChinaHolidayDay(name: "国庆节", kind: .rest),
        "2026-10-03": ChinaHolidayDay(name: "国庆节", kind: .rest),
        "2026-10-10": ChinaHolidayDay(name: "国庆节", kind: .work)
    ]
}

final class JarvisTransferNotificationTests: XCTestCase {
    func testSingleReceivedFileUsesItsNameAndDoesNotRepeat() {
        var batch = JarvisTransferNotificationBatch()
        let id = UUID()
        let notices = batch.notices(for: transfer(id: id, name: "报告.pdf", direction: .upload, status: .completed))
        XCTAssertEqual(notices, [
            JarvisTransferNotification(identifier: "transfer-\(id.uuidString)", body: "已接收：报告.pdf")
        ])
        XCTAssertTrue(batch.notices(for: transfer(id: id, name: "报告.pdf", direction: .upload, status: .completed)).isEmpty)
    }

    func testTextReceiveOmitsTheText() {
        var batch = JarvisTransferNotificationBatch()
        let notices = batch.notices(for: transfer(
            name: "忽略",
            direction: .upload,
            status: .completed,
            text: "这是一段不该出现的文本"
        ))
        XCTAssertEqual(notices.map(\.body), ["已接收一段文本"])
        XCTAssertFalse(notices.contains { $0.body.contains("不该出现") })
    }

    func testEmptyFileNameStillDescribesTheReceive() {
        var batch = JarvisTransferNotificationBatch()
        let notices = batch.notices(for: transfer(name: "  ", direction: .upload, status: .completed))
        XCTAssertEqual(notices.map(\.body), ["已接收一个文件"])
    }

    func testBatchReceiveBecomesOneNoticeWhenTheBatchFinishes() {
        var batch = JarvisTransferNotificationBatch()
        let batchID = UUID()
        let first = batch.notices(for: file("一.pdf", batchID: batchID, count: 3, status: .completed))
        let second = batch.notices(for: file("二.pdf", batchID: batchID, count: 3, status: .completed))
        let third = batch.notices(for: file("三.pdf", batchID: batchID, count: 3, status: .completed))
        XCTAssertTrue(first.isEmpty)
        XCTAssertTrue(second.isEmpty)
        XCTAssertEqual(third, [
            JarvisTransferNotification(identifier: "transfer-batch-\(batchID.uuidString)", body: "已接收 3 个文件")
        ])
    }

    func testFailuresNotifyImmediatelyAndSuccessfulSendsStayQuiet() {
        var batch = JarvisTransferNotificationBatch()
        let received = batch.notices(for: transfer(name: "入站.pdf", direction: .upload, status: .failed))
        let sent = batch.notices(for: transfer(name: "出站.pdf", direction: .download, status: .failed))
        let text = batch.notices(for: transfer(name: "草稿", direction: .download, status: .failed, text: "正文"))
        let success = batch.notices(for: transfer(name: "已发出.pdf", direction: .download, status: .completed))
        XCTAssertEqual(received.map(\.body), ["接收失败：入站.pdf"])
        XCTAssertEqual(sent.map(\.body), ["发送失败：出站.pdf"])
        XCTAssertEqual(text.map(\.body), ["发送失败"])
        XCTAssertFalse(text.contains { $0.body.contains("正文") })
        XCTAssertTrue(success.isEmpty)
    }

    func testCancelledAndActiveTransfersStayQuiet() {
        var batch = JarvisTransferNotificationBatch()
        XCTAssertTrue(batch.notices(for: transfer(name: "a", direction: .upload, status: .cancelled)).isEmpty)
        XCTAssertTrue(batch.notices(for: transfer(name: "b", direction: .upload, status: .active)).isEmpty)
        XCTAssertTrue(batch.notices(for: transfer(name: "c", direction: .download, status: .pending)).isEmpty)
        XCTAssertTrue(batch.notices(for: transfer(name: "d", direction: .upload, status: .pending)).isEmpty)
    }

    func testIncomingOfferNamesTheFileWithoutItsContents() {
        let id = UUID()
        let notice = JarvisTransferNotificationBatch.incomingOffer(
            transfer(id: id, name: "截屏.png", direction: .upload, status: .pending)
        )
        XCTAssertEqual(notice, JarvisTransferNotification(
            identifier: "incoming-offer-\(id.uuidString)",
            body: "收到文件：截屏.png"
        ))
    }

    func testIncomingTextOfferOmitsTheText() {
        let notice = JarvisTransferNotificationBatch.incomingOffer(
            transfer(name: "忽略", direction: .upload, status: .pending, text: "机密正文")
        )
        XCTAssertEqual(notice?.body, "收到一段文本")
        XCTAssertFalse(notice?.body.contains("机密") ?? false)
    }

    func testIncomingBatchOfferUsesOneCount() {
        let batchID = UUID()
        let notice = JarvisTransferNotificationBatch.incomingOffer(
            transfer(name: "一.pdf", direction: .upload, status: .pending, batchID: batchID, batchCount: 3)
        )
        XCTAssertEqual(notice, JarvisTransferNotification(
            identifier: "incoming-offer-\(batchID.uuidString)",
            body: "收到 3 个文件"
        ))
    }

    func testIncomingOfferWithABlankNameStaysGeneric() {
        let notice = JarvisTransferNotificationBatch.incomingOffer(
            transfer(name: " ", direction: .upload, status: .pending)
        )
        XCTAssertEqual(notice?.body, "收到一个文件")
    }

    func testFinishedAndOutboundOffersDoNotAsk() {
        XCTAssertNil(JarvisTransferNotificationBatch.incomingOffer(
            transfer(name: "a", direction: .upload, status: .completed)
        ))
        XCTAssertNil(JarvisTransferNotificationBatch.incomingOffer(
            transfer(name: "b", direction: .download, status: .pending)
        ))
        XCTAssertNil(JarvisTransferNotificationBatch.incomingOffer(
            transfer(name: "c", direction: .upload, status: .accepted)
        ))
    }

    func testMixedBatchCountsOnlyFilesThatArrived() {
        var batch = JarvisTransferNotificationBatch()
        let batchID = UUID()
        let failed = batch.notices(for: file("坏了.pdf", batchID: batchID, count: 3, status: .failed))
        let waiting = batch.notices(for: file("二.pdf", batchID: batchID, count: 3, status: .completed))
        let done = batch.notices(for: file("三.pdf", batchID: batchID, count: 3, status: .completed))
        XCTAssertEqual(failed.map(\.body), ["接收失败：坏了.pdf"])
        XCTAssertTrue(waiting.isEmpty)
        XCTAssertEqual(done.map(\.body), ["已接收 2 个文件"])
    }

    func testBatchWithOnlyFailuresDoesNotAnnounceAReceive() {
        var batch = JarvisTransferNotificationBatch()
        let batchID = UUID()
        let first = batch.notices(for: file("一.pdf", batchID: batchID, count: 2, status: .failed))
        let second = batch.notices(for: file("二.pdf", batchID: batchID, count: 2, status: .failed))
        XCTAssertEqual(first.map(\.body), ["接收失败：一.pdf"])
        XCTAssertEqual(second.map(\.body), ["接收失败：二.pdf"])
    }

    private func file(
        _ name: String,
        batchID: UUID,
        count: Int,
        status: TransferStatus
    ) -> Transfer {
        transfer(name: name, direction: .upload, status: status, batchID: batchID, batchCount: count)
    }

    private func transfer(
        id: UUID = UUID(),
        name: String,
        direction: TransferDirection,
        status: TransferStatus,
        text: String? = nil,
        batchID: UUID? = nil,
        batchCount: Int? = nil
    ) -> Transfer {
        Transfer(
            id: id,
            name: name,
            direction: direction,
            total: 1,
            status: status,
            textContent: text,
            batchID: batchID,
            batchCount: batchCount
        )
    }
}
