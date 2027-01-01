import AppKit
import SwiftUI

struct DesktopLabel: Codable, Equatable {
    var name = ""

    var title: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func displayName(for space: DesktopSpace) -> String {
        title.isEmpty ? space.title : title
    }
}

@MainActor
final class DesktopSpaceLabels {
    static let didExitMissionControl = Notification.Name("DesktopSpaceLabels.didExitMissionControl")

    private let mission = DesktopMissionControl()
    private var store: DesktopLabelStore
    private var panels: [String: DesktopLabelPanel] = [:]
    private var tracking = DesktopLabelTracking.idle
    private var monitor: Task<Void, Never>?
    private var stopObserving: (@MainActor () -> Void)?

    init(defaults: UserDefaults = .standard) {
        store = DesktopLabelStore(defaults: defaults)
        stopObserving = DesktopSpaceSystem.observeMissionControl { [weak self] in
            guard let self else { return }
            tracking.transition()
            track()
        }
        // Jarvis may have started while Mission Control was already open.
        track()
    }

    isolated deinit {
        stop()
    }

    func currentLabels() -> [(DesktopSpace, DesktopLabel)] {
        let spaces = DesktopSpaceSystem.spaces()
        store.update(spaces.map(\.id))
        return spaces.compactMap { space in store.labels[space.id].map { (space, $0) } }
    }

    func rename(_ id: String, to name: String) {
        store.rename(id, to: name)
    }

    private func stop() {
        stopObserving?()
        stopObserving = nil
        monitor?.cancel()
        monitor = nil
        tracking = .idle
        hide()
    }

    private func track() {
        monitor?.cancel()
        hide()
        monitor = Task { [weak self, mission] in
            var visibleRows: [DesktopSpaceRow] = []
            while !Task.isCancelled {
                let sample = await mission.rows()
                guard !Task.isCancelled, let self else { return }
                if sample == nil, tracking == .tracking {
                    NotificationCenter.default.post(name: Self.didExitMissionControl, object: self)
                }
                guard let delay = tracking.nextDelay(for: sample) else {
                    hide()
                    return
                }
                let rows = sample ?? []
                if rows != visibleRows {
                    hide()
                    visibleRows = []
                    if !rows.isEmpty {
                        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                        if let thumbnails = try? await mission.settledThumbnails(for: rows, reduceMotion: reduced) {
                            guard !Task.isCancelled else { return }
                            render(rows, thumbnails: thumbnails, reduceMotion: reduced)
                            visibleRows = rows
                        }
                    }
                }
                try? await Task.sleep(for: delay)
            }
        }
    }

    private func hide() {
        panels.values.forEach { $0.orderOut(nil) }
        panels.removeAll()
    }

    private func render(_ rows: [DesktopSpaceRow], thumbnails: [DesktopThumbnail], reduceMotion: Bool) {
        guard let height = NSScreen.screens.first?.frame.height else { return }
        let entries = currentLabels()
        let frames = DesktopThumbnail.rowsByDisplay(thumbnails, for: entries.map(\.0))
        var items: [String: [DesktopLabelBadge]] = [:]
        for (space, label) in entries {
            let frame: CGRect? = if let row = frames[space.display.uuid] {
                DesktopSpaceRow.settledLabelFrame(row, for: space, primaryHeight: height)
            } else {
                rows.compactMap { $0.labelFrame(for: space, primaryHeight: height) }.first
            }
            guard let frame else { continue }
            let display = space.display
            items[display.uuid, default: []].append(.init(title: label.displayName(for: space), bounds: frame))
        }
        for (uuid, group) in items {
            guard let display = entries.first(where: { $0.0.display.uuid == uuid })?.0.display else { continue }
            var screen = display.bounds
            screen.origin.y = height - display.bounds.maxY
            let panel = DesktopLabelPanel()
            panel.alphaValue = reduceMotion ? 1 : 0
            panel.show(group, on: screen)
            panels[display.uuid] = panel
        }
        guard !reduceMotion, !panels.isEmpty else { return }
        NSAnimationContext.animate(JarvisMotion.content) {
            panels.values.forEach { $0.animator().alphaValue = 1 }
        }
    }
}

/// One stationary, click-through surface per display.
@MainActor
private final class DesktopLabelPanel: NSPanel {
    override var canBecomeKey: Bool {
        false
    }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        animationBehavior = .none
    }

    func show(_ items: [DesktopLabelBadge], on screen: CGRect) {
        let height = max(160, screen.maxY - (items.map(\.bounds.minY).min() ?? screen.maxY))
        let rect = CGRect(x: screen.minX, y: screen.maxY - height, width: screen.width, height: height)
        setFrame(rect, display: false)

        // Batch the glass for a display without merging adjacent labels.
        let container = NSGlassEffectContainerView(frame: CGRect(origin: .zero, size: rect.size))
        let canvas = NSView(frame: container.bounds)
        for item in items {
            canvas.addSubview(item.makeView(relativeTo: rect.origin))
        }
        container.contentView = canvas
        contentView = container
        orderFrontRegardless()
    }
}

struct DesktopLabelBadge {
    let title: String
    let bounds: CGRect

    @MainActor
    func makeView(relativeTo origin: CGPoint) -> NSGlassEffectView {
        let text = NSTextField(labelWithString: title)
        text.font = .systemFont(ofSize: 13, weight: .semibold)
        text.textColor = .labelColor
        text.alignment = .center
        text.maximumNumberOfLines = 1
        text.lineBreakMode = .byTruncatingTail
        // NSTextField's intrinsic width can exclude padding used when truncating.
        let size = text.cell?.cellSize ?? text.intrinsicContentSize
        let inset: CGFloat = 8
        let width = min(bounds.width, max(60, ceil(size.width) + 2 * inset))
        let glass = NSGlassEffectView(frame: CGRect(
            x: bounds.midX - origin.x - width / 2, y: bounds.minY - origin.y,
            width: width, height: bounds.height
        ))
        glass.style = .regular
        glass.cornerRadius = bounds.height / 2
        let content = NSView(frame: glass.bounds)
        text.frame = CGRect(
            x: inset, y: (bounds.height - size.height) / 2,
            width: width - 2 * inset, height: size.height
        )
        content.addSubview(text)
        glass.contentView = content
        return glass
    }
}
