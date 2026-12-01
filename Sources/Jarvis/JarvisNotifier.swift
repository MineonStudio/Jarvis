import AppKit
import Foundation
import LANTransfer

@MainActor
@Observable
final class JarvisNotifier {
    private(set) var preferences: JarvisNotificationPreferences
    private(set) var authorization: JarvisNotificationAuthorization = .notDetermined
    private let defaults: UserDefaults
    private let delivery: any JarvisNotificationDelivering
    private var deliveredHolidays: Set<String>
    private var transferBatch = JarvisTransferNotificationBatch()
    private var holidayTask: Task<Void, Never>?
    private var authorizationRequest: Task<Bool, Never>?
    private var deferredIncomingOfferID: UUID?
    private var announcedIncomingOffers: Set<UUID> = []
    weak var app: AppModel?

    init(defaults: UserDefaults = .standard, delivery: (any JarvisNotificationDelivering)? = nil) {
        self.defaults = defaults
        self.delivery = delivery ?? JarvisSystemNotificationDelivery()
        preferences = JarvisNotificationPreferences.load(from: defaults)
        deliveredHolidays = Set(defaults.stringArray(forKey: JarvisNotificationPreferences.deliveredHolidayKey) ?? [])
    }

    func start() {
        (delivery as? JarvisSystemNotificationDelivery)?.install()
        (delivery as? JarvisSystemNotificationDelivery)?.onOpen = { [weak self] route in
            self?.open(route)
        }
        Task {
            await self.refreshAuthorization()
            guard self.preferences.enabled else { return }
            _ = await self.ensureAuthorization()
        }
        startHolidaySchedule()
    }

    func stop() {
        holidayTask?.cancel()
        holidayTask = nil
    }

    func refreshAuthorization() async {
        authorization = await delivery.authorizationStatus()
    }

    func ensureAuthorization() async -> Bool {
        if let authorizationRequest {
            return await authorizationRequest.value
        }
        guard preferences.enabled else { return false }
        guard authorization == .notDetermined else { return authorization == .authorized }
        let task = Task { @MainActor [weak self] () -> Bool in
            guard let self else { return false }
            let granted = await self.delivery.requestAuthorization()
            let status = await self.delivery.authorizationStatus()
            self.authorization = status == .notDetermined ? (granted ? .authorized : .denied) : status
            return self.authorization == .authorized
        }
        authorizationRequest = task
        let granted = await task.value
        authorizationRequest = nil
        return granted
    }

    func setEnabled(_ enabled: Bool) {
        preferences.enabled = enabled
        persist()
        startHolidaySchedule()
        guard enabled else { return }
        Task { _ = await self.ensureAuthorization() }
    }

    func noteTransfer(_ transfer: Transfer) {
        for notice in transferBatch.notices(for: transfer) {
            submit(
                identifier: notice.identifier,
                title: "文件传输",
                body: notice.body,
                route: .fileTransfer
            )
        }
    }

    func submitMeeting(id: UUID, title: String, body: String, identifier: String) {
        submit(
            identifier: identifier,
            title: "会议记录",
            body: meetingBody(title, body),
            route: .meeting(id)
        )
    }

    func submitRecording(id: UUID, title: String, saved: Bool) {
        submit(
            identifier: "recording-\(saved ? "saved" : "failed")-\(id.uuidString)",
            title: saved ? "屏幕录制已保存" : "屏幕录制保存失败",
            body: displayName(title, fallback: "屏幕录制"),
            route: .screenRecording(id)
        )
    }

    func submitModelDownload(succeeded: Bool) {
        submit(
            identifier: succeeded ? "model-download-ready" : "model-download-failed",
            title: "会议识别模型",
            body: succeeded ? "已下载完成" : "下载失败，请稍后重试",
            route: .meetingModels
        )
    }

    func submitUpdateAvailable(version: String) async -> Bool {
        await post(
            identifier: "update-available-\(version)",
            title: "发现新版本",
            body: version,
            route: .appUpdate
        )
    }

    func submitUpdateFailed() {
        submit(
            identifier: "update-failed",
            title: "更新失败",
            body: "下载没有完成，请稍后重试",
            route: .appUpdate
        )
    }

    func deliverHolidayReminders(now: Date = Date(), calendar: Calendar = .current) async {
        let snapshot = await ChinaHolidaySubscription.shared.cached()
        let reminders = JarvisHolidayReminderPlan.due(
            JarvisHolidayReminderRequest(
                days: snapshot.days,
                now: now,
                calendar: calendar,
                hour: JarvisNotificationPreferences.holidayHour,
                minute: JarvisNotificationPreferences.holidayMinute,
                delivered: deliveredHolidays
            )
        )
        for reminder in reminders {
            let posted = await post(
                identifier: reminder.key,
                title: reminder.title,
                body: reminder.body,
                route: .home,
                ignoresFocus: true
            )
            if posted {
                markHolidayDelivered(reminder.key, now: now, calendar: calendar)
            }
        }
    }

    private func submit(
        identifier: String,
        title: String,
        body: String,
        route: JarvisNotificationRoute,
        ignoresFocus: Bool = false
    ) {
        Task {
            await post(
                identifier: identifier,
                title: title,
                body: body,
                route: route,
                ignoresFocus: ignoresFocus
            )
        }
    }

    private func post(
        identifier: String,
        title: String,
        body: String,
        route: JarvisNotificationRoute,
        ignoresFocus: Bool = false
    ) async -> Bool {
        let gate = JarvisNotificationPolicy.gate(
            preferences: preferences,
            authorization: authorization,
            mainWindowIsKey: Self.mainWindowIsKey,
            ignoresFocus: ignoresFocus
        )
        let allowed: Bool = switch gate {
        case .deliver:
            true
        case .skip:
            false
        case .requestAuthorization:
            await authorizeThenRecheck(ignoresFocus: ignoresFocus)
        }
        guard allowed else { return false }
        return await delivery.deliver(
            identifier: identifier,
            title: title,
            body: body,
            sound: true,
            route: route
        )
    }

    private func authorizeThenRecheck(ignoresFocus: Bool) async -> Bool {
        let granted = await ensureAuthorization()
        guard granted else { return false }
        return JarvisNotificationPolicy.gate(
            preferences: preferences,
            authorization: authorization,
            mainWindowIsKey: Self.mainWindowIsKey,
            ignoresFocus: ignoresFocus
        ) == .deliver
    }

    private func startHolidaySchedule() {
        holidayTask?.cancel()
        holidayTask = nil
        guard preferences.enabled else { return }
        holidayTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.deliverHolidayReminders()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func persist() {
        preferences.save(to: defaults)
    }

    private func markHolidayDelivered(_ key: String, now: Date, calendar: Calendar) {
        deliveredHolidays.insert(key)
        let cutoff = calendar.date(byAdding: .day, value: -3, to: calendar.startOfDay(for: now)) ?? now
        let cutoffKey = ChinaHolidayCalendar.key(for: cutoff, calendar: calendar)
        deliveredHolidays = deliveredHolidays.filter { delivered in
            delivered.count >= 10 && String(delivered.prefix(10)) >= cutoffKey
        }
        defaults.set(deliveredHolidays.sorted(), forKey: JarvisNotificationPreferences.deliveredHolidayKey)
    }

    private func meetingBody(_ title: String, _ body: String) -> String {
        "「\(displayName(title, fallback: "会议"))」\(body)"
    }

    private func displayName(_ title: String, fallback: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    private func open(_ route: JarvisNotificationRoute) {
        guard let app else { return }
        switch route {
        case .home:
            app.selectedSection = .home
        case let .meeting(id):
            app.selectedMeetingID = id
            app.toolUsage.recordOpen(.meetingNotes)
            app.selectedSection = .skill(.meetingNotes)
        case let .screenRecording(id):
            app.screenRecording.pendingRecordID = id
            app.toolUsage.recordOpen(.screenRecording)
            app.selectedSection = .skill(.screenRecording)
        case .fileTransfer:
            revealDeferredIncomingOffer()
            app.toolUsage.recordOpen(.lanTransfer)
            app.selectedSection = .skill(.lanTransfer)
        case .meetingModels:
            app.pendingSettingsSection = .model
            app.selectedSection = .settings
        case .appUpdate:
            app.presentAvailableUpdate()
        }
        JarvisMenuBarController.shared.reopenMainWindow(preservingSelection: true)
    }

    private static var mainWindowIsKey: Bool {
        guard let window = NSApp.windows.first(where: { candidate in
            candidate.identifier?.rawValue == JarvisAppIdentity.mainWindowSceneID
                || candidate.frameAutosaveName == JarvisMainWindowController.frameAutosaveName
        }) else { return false }
        return window.isKeyWindow && window.isVisible && !window.isMiniaturized
    }
}

extension JarvisNotifier {
    func shouldPresentIncomingOffer(_ transfer: Transfer) -> Bool {
        if Self.mainWindowIsKey {
            return true
        }
        return !noteIncomingOffer(transfer)
    }

    func clearDeferredIncomingOffer(id: UUID) {
        guard deferredIncomingOfferID == id else { return }
        deferredIncomingOfferID = nil
    }

    func revealDeferredIncomingOffer() {
        guard let id = deferredIncomingOfferID else { return }
        deferredIncomingOfferID = nil
        ShareStore.shared.revealIncomingOffer(id)
    }
}

private extension JarvisNotifier {
    func noteIncomingOffer(_ transfer: Transfer) -> Bool {
        guard let notice = JarvisTransferNotificationBatch.incomingOffer(transfer) else { return false }
        guard announcedIncomingOffers.insert(transfer.id).inserted else { return true }
        let offerID = transfer.id
        deferredIncomingOfferID = offerID
        Task { [weak self] in
            await self?.deliverIncomingOffer(offerID, notice: notice)
        }
        return true
    }

    func deliverIncomingOffer(_ id: UUID, notice: JarvisTransferNotification) async {
        let posted = await post(
            identifier: notice.identifier,
            title: "文件传输",
            body: notice.body,
            route: .fileTransfer
        )
        guard !posted, deferredIncomingOfferID == id else { return }
        deferredIncomingOfferID = nil
        presentIncomingOffer(id)
    }

    func presentIncomingOffer(_ id: UUID) {
        ShareStore.shared.revealIncomingOffer(id)
        guard let app else { return }
        app.toolUsage.recordOpen(.lanTransfer)
        app.selectedSection = .skill(.lanTransfer)
        JarvisMenuBarController.shared.reopenMainWindow(preservingSelection: true)
    }
}
