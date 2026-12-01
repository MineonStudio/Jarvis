import AppKit
import JarvisDesignSystem
import LANTransfer
import SwiftUI

enum JarvisApplicationPresentation {
    static let activationPolicy: NSApplication.ActivationPolicy = .regular
    static let terminateAfterLastWindowClosed = false
}

@main
@MainActor
struct JarvisApp: App {
    @NSApplicationDelegateAdaptor(JarvisApplicationDelegate.self) private var applicationDelegate
    private let menuBarController = JarvisMenuBarController.shared
    @State private var appModel: AppModel
    private let mainThreadHealthMonitor = MainThreadHealthMonitor()
    private let memoryPressureMonitor: JarvisMemoryPressureMonitor

    init() {
        NSApplication.shared.setActivationPolicy(JarvisApplicationPresentation.activationPolicy)
        JarvisLog.notice(
            category: .lifecycle,
            event: "process.started",
            fields: [
                "processID": String(ProcessInfo.processInfo.processIdentifier),
                "bundlePath": JarvisLogRedactor.path(Bundle.main.bundleURL.path)
            ]
        )

        let appModel = AppModel()
        // Determine first launch before recording this installation.
        JarvisInstallSource.recordIfMissing()
        _appModel = State(initialValue: appModel)
        ShareStore.shared.presentsIncomingOffer = { [weak appModel] transfer in
            appModel?.notifications.shouldPresentIncomingOffer(transfer) ?? true
        }
        ShareStore.shared.onTransferEvent = { [weak appModel] transfer in
            if transfer.status != .pending {
                appModel?.notifications.clearDeferredIncomingOffer(id: transfer.id)
            }
            let fields = [
                "direction": transfer.direction.rawValue,
                "status": transfer.status.rawValue,
                "bytes": String(transfer.done),
                "totalBytes": String(transfer.total),
                "reason": transfer.status == .failed ? transfer.detail : ""
            ]
            switch transfer.status {
            case .pending:
                JarvisLog.info(category: .network, event: "lanTransfer.waiting", fields: fields)
            case .accepted:
                JarvisLog.info(category: .network, event: "lanTransfer.accepted", fields: fields)
            case .active:
                JarvisLog.info(category: .network, event: "lanTransfer.started", fields: fields)
            case .completed:
                JarvisLog.notice(category: .network, event: "lanTransfer.completed", result: "success", fields: fields)
                if transfer.direction == .upload {
                    appModel?.showToast("已接收：\(transfer.name)")
                }
                appModel?.notifications.noteTransfer(transfer)
            case .failed:
                JarvisLog.error(category: .network, event: "lanTransfer.failed", result: "failure", fields: fields)
                appModel?.showToast("\(transfer.direction.rawValue)失败：\(transfer.detail)")
                appModel?.notifications.noteTransfer(transfer)
            case .cancelled:
                JarvisLog.notice(category: .network, event: "lanTransfer.cancelled", result: "cancelled", fields: fields)
            }
        }
        memoryPressureMonitor = JarvisMemoryPressureMonitor {
            Task { @MainActor in
                JarvisThumbnailCache.purge()
                ClipboardItemPreview.purgeVideoThumbnailCache()
                WallpaperImageLoader.purgeCache()
            }
        }
        mainThreadHealthMonitor.start()
        JarvisPerformance.emit("application initialized")
        // Bind before the status item is installed. Menu actions must remain
        // usable even when the main window has not appeared yet.
        menuBarController.bind(app: appModel)
        applicationDelegate.appModel = appModel
    }

    var body: some Scene {
        Window(JarvisAppIdentity.displayName, id: JarvisAppIdentity.mainWindowSceneID) {
            JarvisRootView(appModel: appModel)
        }
        .windowToolbarStyle(.unified)
        // Keep the toolbar to one row so module-specific labels cannot change
        // the main content's vertical origin as navigation changes.
        .windowToolbarLabelStyle(fixed: .iconOnly)
        .commands {
            CommandGroup(replacing: .sidebar) {}
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { appModel.openSettings() }
                    .keyboardShortcut(",", modifiers: .command)
                    .disabled(!appModel.onboarding.isCompleted)
            }
            LANTransferCommands()
        }
    }
}

private struct JarvisRootView: View {
    let appModel: AppModel
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var shareStore = ShareStore.shared

    @StateObject private var mainWindowController = JarvisMainWindowController()
    @State private var onboardingContentSize: CGSize?

    var body: some View {
        Group {
            if appModel.onboarding.isCompleted {
                ContentView(initialSection: appModel.selectedSection)
            } else {
                JarvisOnboardingView { onboardingContentSize = $0 }
            }
        }
        .environment(appModel)
        .environmentObject(appModel.resumeWorkspace)
        .tint(appModel.accentColorPreference.resolvedColor)
        .accentColor(appModel.accentColorPreference.resolvedColor)
        .jarvisTheme(
            appModel.themePreference,
            systemColorScheme: appModel.systemColorScheme
        )
        .frame(
            minWidth: appModel.onboarding.isCompleted
                ? JarvisMainWindowController.minimumWindowSize.width : nil,
            minHeight: appModel.onboarding.isCompleted
                ? JarvisMainWindowController.minimumWindowSize.height : nil
        )
        .overlay {
            if let prompt = appModel.taskPermissionPrompt {
                JarvisTaskPermissionOverlay(prompt: prompt)
                    .environment(appModel)
                    .environment(\.jarvisFlatControls, true)
                    .environment(\.jarvisContentButtonShadows, true)
            }
        }
        .alert(shareStore.incomingOffer?.incomingPromptTitle ?? "接收文件", isPresented: Binding(
            get: { shareStore.incomingOffer != nil },
            set: { _ in }
        )) {
            Button("取消", role: .cancel) {
                if let offer = shareStore.incomingOffer {
                    shareStore.cancel(offer.id)
                }
            }
            Button(shareStore.incomingOffer?.incomingPromptConfirm ?? "下载") {
                if let offer = shareStore.incomingOffer {
                    shareStore.acceptIncoming(offer.id)
                }
            }
        } message: {
            if let offer = shareStore.incomingOffer {
                Text(offer.incomingPromptMessage)
            }
        }
        .jarvisToastOverlay(appModel.toast(for: .main))
        .animation(.easeInOut(duration: 0.2), value: appModel.taskPermissionPrompt)
        // Keep the system title-bar region and its native window controls.
        // Apple recommends removing only the title and toolbar background
        // when content should extend beneath that region.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbar(removing: .title)
        .background(JarvisMainWindowAccessor(
            controller: mainWindowController,
            isOnboardingPresented: !appModel.onboarding.isCompleted,
            onboardingContentSize: onboardingContentSize
        ))
        .background(JarvisFirstFrameProbe().frame(width: 1, height: 1))
        .onAppear {
            appModel.refreshPermissionStatus()
            JarvisMenuBarController.shared.bind {
                openWindow(id: JarvisAppIdentity.mainWindowSceneID)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            appModel.refreshPermissionStatus()
            Task { await appModel.notifications.refreshAuthorization() }
            if let prompt = appModel.taskPermissionPrompt,
               appModel.isRequiredPermissionGranted(prompt.permission)
            {
                appModel.taskPermissionPrompt = nil
            }
        }
    }
}

@MainActor
private final class JarvisApplicationDelegate: NSObject, NSApplicationDelegate {
    private let menuBarController = JarvisMenuBarController.shared
    private let instanceCoordinator = JarvisInstanceCoordinator()
    private var screenParametersObserver: (any NSObjectProtocol)?
    weak var appModel: AppModel?

    func applicationDidFinishLaunching(_: Notification) {
        NSApp.setActivationPolicy(JarvisApplicationPresentation.activationPolicy)
        menuBarController.install()
        appModel?.notifications.app = appModel
        appModel?.notifications.start()
        appModel?.configureAutomaticUpdates()
        appModel?.configureWindowDragLayout()
        let appModel = appModel
        Task { @MainActor in
            appModel?.prepareSelectedWebPlatforms()
        }
        NSApp.activate()
        // 挂在委托上而不是主窗口上：主窗口关着时贴图也可能还在。
        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.appModel?.handleScreenParametersChange()
            }
        }
        JarvisLog.info(
            category: .lifecycle,
            event: "application.didFinishLaunching"
        )
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        JarvisLog.info(
            category: .window,
            event: "application.reopen",
            fields: ["hasVisibleWindows": String(flag)]
        )
        if !flag {
            menuBarController.reopenMainWindow()
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        JarvisApplicationPresentation.terminateAfterLastWindowClosed
    }

    func applicationWillTerminate(_: Notification) {
        appModel?.windowDragLayoutController?.stop()
        appModel?.windowLayoutPickerController?.cancel()
        appModel?.performPermissionResetAndRelaunchIfNeeded()
        if let screenParametersObserver {
            NotificationCenter.default.removeObserver(screenParametersObserver)
        }
        JarvisLog.notice(category: .lifecycle, event: "application.willTerminate")
        // 日志写入是异步批量的，退出前把还没落盘的事件写完。
        JarvisLog.flush()
    }

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        guard let appModel else { return .terminateNow }

        if appModel.screenRecording.isActive {
            guard appModel.screenRecording.phase == .recording || appModel.screenRecording.phase == .paused else {
                let alert = NSAlert()
                alert.messageText = "屏幕录制正在准备或保存"
                alert.informativeText = "请等待操作完成，或取消倒计时后再退出。"
                alert.runModal()
                return .terminateCancel
            }
            let alert = NSAlert()
            alert.messageText = "正在进行屏幕录制"
            alert.informativeText = "退出前将停止录制并保存视频。"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "停止并保存后退出")
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
            Task { @MainActor in
                await appModel.screenRecording.stop()
                let mayExit = appModel.screenRecording.lastSaveSucceeded
                    && Self.confirmResumeDiscardIfNeeded(appModel) && appModel.launchPreparedUpdateInstaller()
                if !mayExit {
                    appModel.cancelPermissionResetAndRelaunch()
                }
                NSApp.reply(toApplicationShouldTerminate: mayExit)
            }
            return .terminateLater
        }

        if appModel.meetingCurrentRecordingID != nil {
            let alert = NSAlert()
            alert.messageText = "正在录音"
            alert.informativeText = "退出将停止录音并保留已写入的原始音频。转写不会在退出时继续，可稍后重新处理。"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "停止录音并退出")
            guard alert.runModal() != .alertFirstButtonReturn else {
                appModel.cancelPermissionResetAndRelaunch()
                return .terminateCancel
            }
            Task { @MainActor in
                await appModel.finalizeMeetingRecordingForTermination()
                let mayExit = Self.confirmResumeDiscardIfNeeded(appModel)
                    && appModel.launchPreparedUpdateInstaller()
                if !mayExit {
                    appModel.cancelPermissionResetAndRelaunch()
                }
                NSApp.reply(toApplicationShouldTerminate: mayExit)
            }
            return .terminateLater
        }

        guard Self.confirmResumeDiscardIfNeeded(appModel),
              appModel.launchPreparedUpdateInstaller()
        else {
            appModel.cancelPermissionResetAndRelaunch()
            return .terminateCancel
        }
        return .terminateNow
    }

    private static func confirmResumeDiscardIfNeeded(_ appModel: AppModel) -> Bool {
        guard appModel.resumeWorkspace.requiresSaveBeforeNewResume else {
            return true
        }
        let alert = NSAlert()
        alert.messageText = "简历尚未保存"
        alert.informativeText = "退出后未保存的简历内容会丢失。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "不保存并退出")
        return alert.runModal() != .alertFirstButtonReturn
    }
}
