import AppKit

@MainActor
private final class FixtureDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var manualFrame: CGRect?

    /// Simulate an app restoring the last user size shortly after accepting an AX resize.
    func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let manualFrame, window.frame.size != manualFrame.size else { return }
        self.manualFrame = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            window.setFrame(manualFrame, display: true)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        true
    }
}

/// Independent process for testing WindowServer discovery without AX permission.
@main
@MainActor
struct WindowLayoutFixture {
    static func main() {
        let app = NSApplication.shared
        let delegate = FixtureDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        let window = NSWindow(
            contentRect: CGRect(x: 100, y: 90, width: 973, height: 709),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
        )
        window.level = .floating
        window.title = "Jarvis 布局验证窗口"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.minSize = CGSize(width: 200, height: 160)
        let label = NSTextField(labelWithString: "拖动此窗口，验证其他应用的窗口布局")
        label.font = .systemFont(ofSize: 20)
        label.alignment = .center
        label.frame = CGRect(x: 40, y: 210, width: 560, height: 40)
        window.contentView?.addSubview(label)
        window.makeKeyAndOrderFront(nil)
        if CommandLine.arguments.contains("--restore-once") {
            delegate.manualFrame = window.frame
            window.delegate = delegate
        }
        app.activate(ignoringOtherApps: true)
        withExtendedLifetime(delegate) { app.run() }
    }
}
