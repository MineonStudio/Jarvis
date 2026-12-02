import AppKit
import SwiftUI

/// One window for the classic NES library. Opening another game replaces the one on screen.
@MainActor
final class ClassicNESWindowController: NSObject, NSWindowDelegate {
    static let shared = ClassicNESWindowController()

    private var window: NSWindow?
    private var engine: ClassicNESEngine?
    private static let defaultContentSize = NSSize(width: 960, height: 720)
    private static let minimumContentSize = NSSize(width: 640, height: 480)

    override private init() {
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshPause), name: NSApplication.didBecomeActiveNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshPause), name: NSApplication.didResignActiveNotification, object: nil
        )
    }

    func show(game: ClassicNESGame) {
        if window == nil {
            makeWindow()
        }
        replace(game)
        guard let window else { return }
        if !window.isVisible {
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        refreshPause()
    }

    @objc private func refreshPause() {
        let playing = NSApp.isActive && window?.isVisible == true && window?.isMiniaturized == false
        engine?.setPaused(!playing)
    }

    private func replace(_ game: ClassicNESGame) {
        engine?.stop()
        let engine = ClassicNESEngine(game: game)
        self.engine = engine
        let hosting = NSHostingView(rootView: ClassicNESPlayView(engine: engine, onClose: { [weak self] in
            self?.window?.performClose(nil)
        }))
        hosting.sizingOptions = []
        window?.contentView = hosting
        window?.title = game.name
    }

    private func makeWindow() {
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        let available = screen?.visibleFrame.size ?? Self.defaultContentSize
        let scale = min(1, available.width / Self.defaultContentSize.width, available.height / Self.defaultContentSize.height)
        let contentSize = NSSize(
            width: Self.defaultContentSize.width * scale,
            height: Self.defaultContentSize.height * scale
        )
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.backgroundColor = .black
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentMinSize = NSSize(
            width: min(Self.minimumContentSize.width, contentSize.width),
            height: min(Self.minimumContentSize.height, contentSize.height)
        )
        window.setContentSize(contentSize)
        self.window = window
    }

    func windowDidBecomeKey(_: Notification) {
        refreshPause()
    }

    func windowDidResignKey(_: Notification) {
        refreshPause()
    }

    func windowDidMiniaturize(_: Notification) {
        engine?.setPaused(true)
    }

    func windowDidDeminiaturize(_: Notification) {
        refreshPause()
    }

    func windowShouldClose(_: NSWindow) -> Bool {
        engine?.stop()
        engine = nil
        return true
    }
}
