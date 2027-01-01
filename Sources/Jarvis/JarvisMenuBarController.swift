import AppKit

@MainActor
final class JarvisMenuBarController: NSObject, NSMenuDelegate {
    static let shared = JarvisMenuBarController()
    static let menuBarTitle = "JARVIS"
    static let menuBarIconPointSize = NSSize(width: 22, height: 22)
    static let menuBarAutosaveName = NSStatusItem.AutosaveName(
        "\(JarvisAppIdentity.bundleIdentifier).primary-status-item"
    )

    private static let speedKey = "menuBar.showNetworkSpeed"
    private let defaults: UserDefaults
    private var speedTask: Task<Void, Never>?
    private var speed: MenuBarNetworkSpeed?
    private let speedMenuItem = NSMenuItem(
        title: "在菜单栏显示网速",
        action: #selector(toggleNetworkSpeed),
        keyEquivalent: ""
    )

    private var app: AppModel?
    private var openMainWindowAction: (() -> Void)?
    private var statusItem: NSStatusItem?
    private var appearanceObservation: NSKeyValueObservation?
    /// The appearance the status item was last styled for. Assigning a status
    /// item button's image, title, and cell makes AppKit re-notify
    /// `effectiveAppearance`, so an observer that always restyles feeds itself
    /// — measured at roughly 2,600 notifications a second, which pinned the
    /// main thread at a full core and starved everything else, typing included.
    private var lastStyledAppearanceName: NSAppearance.Name?
    private var menuConfigured = false
    private var isMeetingRecording = false
    private var isScreenRecording = false
    private var screenRecordingElapsed: TimeInterval = 0
    private var screenRecordingPaused = false
    private var meetingElapsed: TimeInterval = 0
    private var meetingModelsReady = true
    private var lastRenderedMeetingElapsedSeconds = -1
    private var lastRenderedRecording = false
    private let menu = NSMenu()
    private let screenshotMenuItem = NSMenuItem(
        title: "框选截图",
        action: #selector(captureScreenshot),
        keyEquivalent: ""
    )
    private let clipboardMenuItem = NSMenuItem(
        title: "打开剪贴板",
        action: #selector(openClipboardPanel),
        keyEquivalent: ""
    )
    private let meetingMenuItem = NSMenuItem(
        title: "开始录制会议",
        action: #selector(toggleMeetingRecording),
        keyEquivalent: ""
    )
    private let windowLayoutMenuItem = NSMenuItem(
        title: "窗口布局…",
        action: #selector(showWindowLayoutPicker),
        keyEquivalent: ScreenshotShortcut.windowLayoutDefault.menuKeyEquivalent
    )
    private let screenRecordingMenuItem = NSMenuItem(title: "屏幕录制…", action: #selector(toggleScreenRecording), keyEquivalent: "")

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init()
        speedMenuItem.state = (defaults.object(forKey: Self.speedKey) as? Bool ?? true) ? .on : .off
    }

    func updateScreenRecordingState(active: Bool, paused: Bool, elapsed: TimeInterval) {
        isScreenRecording = active
        screenRecordingPaused = paused
        screenRecordingElapsed = elapsed
        screenRecordingMenuItem.title = active ? "停止屏幕录制" : "屏幕录制…"
        refreshStatusItemPresentation()
    }

    deinit {
        speedTask?.cancel()
        appearanceObservation?.invalidate()
    }

    func bind(app: AppModel) {
        self.app = app
        updateMeetingRecordingState(
            isRecording: app.meetingCurrentRecordingID != nil,
            elapsed: app.meetingElapsed,
            modelsReady: app.meetingModelsReady
        )
    }

    func bind(openMainWindowAction: @escaping () -> Void) {
        self.openMainWindowAction = openMainWindowAction
    }

    func install() {
        guard statusItem == nil else { return }
        guard NSApp.isRunning else {
            DispatchQueue.main.async { [weak self] in
                self?.install()
            }
            return
        }

        configureMenuIfNeeded()

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = Self.menuBarAutosaveName
        self.statusItem = statusItem
        statusItem.menu = menu
        statusItem.isVisible = true

        if let button = statusItem.button {
            refreshStatusItemPresentation(button)
            appearanceObservation = button.observe(
                \.effectiveAppearance,
                options: [.initial, .new]
            ) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.refreshStatusItemPresentationForAppearanceChange()
                }
            }
        }
    }

    func updateMeetingRecordingState(
        isRecording: Bool,
        elapsed: TimeInterval,
        modelsReady: Bool = true
    ) {
        isMeetingRecording = isRecording
        meetingElapsed = max(0, elapsed)
        meetingModelsReady = modelsReady
        let seconds = Int(meetingElapsed.rounded(.down))
        let shouldRefreshImage = isRecording != lastRenderedRecording
            || (isRecording && seconds != lastRenderedMeetingElapsedSeconds)
        if shouldRefreshImage {
            lastRenderedRecording = isRecording
            lastRenderedMeetingElapsedSeconds = seconds
            refreshStatusItemPresentation()
        }
        updateMeetingMenuItem()
    }

    func configuredMenuForTesting() -> NSMenu {
        configureMenuIfNeeded()
        return menu
    }

    func menuWillOpen(_: NSMenu) {
        guard let app else { return }
        screenshotMenuItem.title = "框选截图"
        configureMenuShortcut(screenshotMenuItem, with: app.screenshotShortcut)
        if let shortcut = app.screenRecording.shortcuts.bindings["open"] {
            configureMenuShortcut(screenRecordingMenuItem, with: shortcut)
        } else {
            screenRecordingMenuItem.keyEquivalent = ""
        }
        clipboardMenuItem.title = "打开剪贴板"
        configureMenuShortcut(clipboardMenuItem, with: app.clipboardShortcut)
        updateMeetingMenuItem()
        configureMenuShortcut(meetingMenuItem, with: app.meetingShortcut)
        configureMenuShortcut(windowLayoutMenuItem, with: app.windowLayoutShortcut)
        for item in menu.items where !item.isSeparatorItem {
            item.isEnabled = true
        }
    }

    private func configureMenuIfNeeded() {
        guard !menuConfigured else { return }
        menuConfigured = true
        menu.delegate = self
        menu.autoenablesItems = false

        addMenuItem(screenshotMenuItem)
        addMenuItem(screenRecordingMenuItem)
        configureMenuShortcut(screenRecordingMenuItem, with: .screenRecordingDefault)
        addMenuItem(clipboardMenuItem)
        addMenuItem(meetingMenuItem)

        windowLayoutMenuItem.keyEquivalentModifierMask = []
        addMenuItem(windowLayoutMenuItem)

        menu.addItem(.separator())
        addMenuItem(speedMenuItem)

        menu.addItem(.separator())
        addMenuItem(
            title: "退出Jarvis",
            action: #selector(terminate),
            keyEquivalent: "q"
        )
    }

    private func addMenuItem(
        title: String,
        action: Selector,
        keyEquivalent: String = ""
    ) {
        addMenuItem(NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent))
    }

    private func addMenuItem(_ item: NSMenuItem) {
        item.target = self
        item.isEnabled = true
        menu.addItem(item)
    }

    private func configureMenuShortcut(_ item: NSMenuItem, with shortcut: ScreenshotShortcut) {
        item.keyEquivalent = shortcut.menuKeyEquivalent
        item.keyEquivalentModifierMask = shortcut.modifierFlags
    }

    private func styleStatusItemButton(_ button: NSStatusBarButton) {
        // Leave the tint to the status bar. With a template image, AppKit
        // derives the foreground from the status item's current menu-bar
        // material, including wallpaper-driven contrast changes.
        button.contentTintColor = nil
        button.isBordered = false
        button.font = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        button.cell?.font = button.font
        button.wantsLayer = true
        button.layer?.backgroundColor = nil
        button.layer?.cornerRadius = 0
        button.layer?.masksToBounds = false

        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.title = ""
        button.attributedTitle = NSAttributedString(string: "")
        (button.cell as? NSButtonCell)?.attributedTitle = button.attributedTitle

        renderIcon(on: button)
    }

    /// Restyles only when the menu bar appearance really changed. The
    /// notifications themselves arrive in a loop, so comparing against the
    /// appearance the button was last drawn for is what breaks it.
    private func refreshStatusItemPresentationForAppearanceChange() {
        guard let button = statusItem?.button else { return }
        let appearanceName = button.effectiveAppearance.name
        guard appearanceName != lastStyledAppearanceName else { return }
        lastStyledAppearanceName = appearanceName
        refreshStatusItemPresentation(button)
    }

    private func refreshStatusItemPresentation(_ button: NSStatusBarButton? = nil) {
        guard let button = button ?? statusItem?.button else { return }
        updateSpeedMonitoring()
        if isMeetingRecording || isScreenRecording {
            let duration = isScreenRecording ? screenRecordingElapsed : meetingElapsed
            button.image = MeetingRecordingStyle.makeStatusBarImage(for: duration)
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
            button.contentTintColor = nil
            button.isBordered = false
            button.title = ""
            button.attributedTitle = NSAttributedString(string: "")
            button.wantsLayer = true
            button.layer?.backgroundColor = nil
            button.layer?.cornerRadius = 0
            button.layer?.masksToBounds = false
            button.setAccessibilityLabel(
                "\(isScreenRecording ? "屏幕录制" : "会议录音")\(screenRecordingPaused && isScreenRecording ? "已暂停" : "进行中")，\(MeetingRecordingStyle.formatDuration(duration))"
            )
        } else {
            styleStatusItemButton(button)
        }
    }

    private func updateMeetingMenuItem() {
        meetingMenuItem.title = isMeetingRecording
            ? MeetingRecordingStyle.stopActionTitle(for: meetingElapsed)
            : "开始录制会议"
        meetingMenuItem.isEnabled = isMeetingRecording || meetingModelsReady
    }

    @objc private func captureScreenshot() {
        app?.captureScreenshot()
    }

    @objc private func toggleScreenRecording() {
        app?.screenRecording.handlePrimaryShortcut()
    }

    func reopenMainWindow(preservingSelection: Bool = false) {
        if !preservingSelection {
            app?.selectedSection = .home
        }
        showMainWindow(requiresMainScene: preservingSelection)
    }

    private func showMainWindow(requiresMainScene: Bool = false) {
        NSApp.activate(ignoringOtherApps: true)

        let mainWindow = NSApp.windows.first { window in
            window.identifier?.rawValue == JarvisAppIdentity.mainWindowSceneID
                || window.frameAutosaveName == JarvisMainWindowController.frameAutosaveName
        }
        if let mainWindow, mainWindow.isMiniaturized {
            mainWindow.deminiaturize(nil)
            mainWindow.makeKeyAndOrderFront(nil)
            return
        }
        if let mainWindow, mainWindow.isVisible {
            mainWindow.makeKeyAndOrderFront(nil)
            return
        }

        if requiresMainScene {
            openMainWindowAction?()
            return
        }

        if let window = NSApp.windows.first(where: { window in
            window.canBecomeKey && window.isVisible && !window.isMiniaturized
                && !(window is NSPanel)
        }) {
            window.makeKeyAndOrderFront(nil)
            return
        }

        if let window = NSApp.windows.first(where: { window in
            window.canBecomeKey && window.isMiniaturized
        }) {
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
            return
        }

        // WindowGroup removes its NSWindow after the user closes the last
        // window. Recreate the scene through SwiftUI instead of trying to
        // front a stale AppKit window reference.
        openMainWindowAction?()
    }

    @objc private func openClipboardPanel() {
        app?.showClipboardPanel()
    }

    @objc private func toggleMeetingRecording() {
        app?.toggleMeetingRecording()
    }

    @objc private func showWindowLayoutPicker() {
        app?.showWindowLayoutPicker()
    }

    @objc private func terminate() {
        NSApp.terminate(nil)
    }
}

extension JarvisMenuBarController {
    static func makeMenuBarIcon(speed: MenuBarNetworkSpeed? = nil) -> NSImage {
        // Draw the vector at the status item's backing scale, without a large
        // intermediate bitmap or a second pass over its alpha channel.
        let iconSize = menuBarIconPointSize
        let size = NSSize(width: iconSize.width + (speed == nil ? 0 : MenuBarNetworkSpeed.width), height: iconSize.height)
        let image = NSImage(size: size, flipped: true) { frame in
            let bounds = NSRect(origin: .zero, size: iconSize)
            NSColor.black.setFill()
            let body = NSBezierPath(cgPath: JarvisMascotVector.fittedPath(JarvisMascotVector.bodyPath, in: bounds).cgPath)
            body.windingRule = .evenOdd
            body.fill()
            NSBezierPath(cgPath: JarvisMascotVector.fittedPath(JarvisMascotVector.eyesPath, in: bounds).cgPath).fill()
            speed?.draw(in: frame)
            return true
        }
        image.isTemplate = true
        return image
    }
}

private extension JarvisMenuBarController {
    @objc func toggleNetworkSpeed() {
        let enabled = speedMenuItem.state != .on
        defaults.set(enabled, forKey: Self.speedKey)
        speedMenuItem.state = enabled ? .on : .off
        refreshStatusItemPresentation()
    }

    func updateSpeedMonitoring() {
        guard speedMenuItem.state == .on, !isMeetingRecording, !isScreenRecording else {
            speedTask?.cancel()
            speedTask = nil
            speed = nil
            return
        }
        guard speedTask == nil else { return }
        speed = MenuBarNetworkSpeed(NetworkRates())
        speedTask = Task.detached(priority: .utility) { [weak self] in
            var sampler = NetworkRateSampler()
            _ = sampler.sample()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1), tolerance: .milliseconds(80)) } catch { return }
                let reading = MenuBarNetworkSpeed(sampler.sample() ?? NetworkRates())
                await self?.displaySpeed(reading)
            }
        }
    }

    func renderIcon(on button: NSStatusBarButton) {
        button.image = Self.makeMenuBarIcon(speed: speed)
        if let speed {
            button.setAccessibilityLabel("\(Self.menuBarTitle)，上传 \(speed.upload)，下载 \(speed.download)")
        } else {
            button.setAccessibilityLabel(Self.menuBarTitle)
        }
    }

    func displaySpeed(_ reading: MenuBarNetworkSpeed) {
        guard !Task.isCancelled, reading != speed, let button = statusItem?.button else { return }
        speed = reading
        renderIcon(on: button)
    }
}
