import AppKit
import ApplicationServices

enum DesktopAX {
    static func application(_ identifier: String) -> AXUIElement? {
        guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first else { return nil }
        let app = AXUIElementCreateApplication(running.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.3)
        return app
    }

    static func value<T>(_ item: AXUIElement, _ attribute: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, attribute as CFString, &value) == .success else { return nil }
        return value as? T
    }

    static func children(_ item: AXUIElement) -> [AXUIElement] {
        value(item, kAXChildrenAttribute) ?? []
    }

    static func identifier(_ item: AXUIElement) -> String {
        value(item, kAXIdentifierAttribute) ?? ""
    }

    static func frame(_ item: AXUIElement) -> CGRect? {
        guard let position: CFTypeRef = value(item, kAXPositionAttribute),
              let size: CFTypeRef = value(item, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &extent) else { return nil }
        return CGRect(origin: point, size: extent)
    }
}

struct DesktopSpaceRow: Equatable {
    let bar: CGRect
    let items: [CGRect]

    static func settledLabelFrame(_ row: [CGRect], for space: DesktopSpace, primaryHeight: CGFloat) -> CGRect? {
        guard row.count == space.slotCount, row.indices.contains(space.slot) else { return nil }
        let thumbnail = row[space.slot]
        let screen = space.display.bounds
        let width: CGFloat
        if thumbnail.width < thumbnail.height {
            // Expand symmetrically up to the adjacent slot midpoints or screen edges.
            let x = thumbnail.midX
            let left = space.slot > 0 ? x - row[space.slot - 1].midX : 2 * (x - screen.minX)
            let right = space.slot + 1 < row.count ? row[space.slot + 1].midX - x : 2 * (screen.maxX - x)
            width = min(left, right) - 6
        } else {
            width = min(146, thumbnail.width - 24)
        }
        let bottom = thumbnail.maxY - 28
        guard width >= 42, bottom - 24 >= screen.minY else { return nil }
        return CGRect(x: thumbnail.midX - width / 2, y: primaryHeight - bottom, width: width, height: 24)
    }

    func labelFrame(for space: DesktopSpace, primaryHeight: CGFloat) -> CGRect? {
        guard bar.origin == space.display.bounds.origin, items.count == space.slotCount,
              items.indices.contains(space.slot), bar.height >= 80 else { return nil }
        // WindowManager reports thumbnail centers as AXPosition. Older Dock
        // versions report the top-left. Normalize before measuring the gaps.
        let centered = abs(items[space.slot].minY - bar.midY) < bar.height * 0.22
        let row = centered ? items.map { $0.offsetBy(dx: -$0.width / 2, dy: -$0.height / 2) } : items
        guard abs(row[space.slot].maxY - bar.maxY) < 36,
              let frame = Self.settledLabelFrame(row, for: space, primaryHeight: primaryHeight),
              frame.minX >= bar.minX, frame.maxX <= bar.maxX else { return nil }
        return frame
    }
}

/// Keep cross-process accessibility reads off the main thread. No window titles or pixels are needed.
actor DesktopMissionControl {
    /// Wait out the initial slide without sampling. Before displaying anything,
    /// confirm the session, layout and actual thumbnail positions are still valid.
    func settledThumbnails(for layout: [DesktopSpaceRow], reduceMotion: Bool) async throws -> [DesktopThumbnail]? {
        if !reduceMotion {
            try await Task.sleep(for: .milliseconds(500))
        }
        let owner = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.WindowManager").first?.processIdentifier
        var readiness = DesktopLabelReadiness()
        var ids: [CGWindowID] = []
        let expectedCount = layout.reduce(0) { $0 + $1.items.count }
        // Avoid continuous WindowServer reads if a system version exposes
        // only some of the thumbnail windows. The next AX check can retry.
        for _ in 0 ..< 5 {
            try Task.checkCancellation()
            guard rows() == layout else { return nil }
            let thumbnails = owner.map { DesktopThumbnail.read(ids: ids, owner: $0) } ?? []
            if readiness.isStable(thumbnails, rows: layout) {
                return thumbnails
            }
            ids = thumbnails.count == expectedCount ? thumbnails.map(\.id) : []
            try await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    private func lists() -> [AXUIElement] {
        for identifier in ["com.apple.WindowManager", "com.apple.dock"] {
            guard let app = DesktopAX.application(identifier) else { continue }
            let roots = DesktopAX.children(app)
            let displays = roots.filter { DesktopAX.identifier($0) == "mc.display" }
                + roots.filter { DesktopAX.identifier($0) == "mc" }.flatMap(DesktopAX.children)
            let lists = displays.flatMap(DesktopAX.children).filter { DesktopAX.identifier($0) == "mc.spaces" }
                .flatMap(DesktopAX.children).filter { DesktopAX.identifier($0) == "mc.spaces.list" }
            if !lists.isEmpty {
                return lists
            }
        }
        return []
    }

    /// A collapsed bar still belongs to an open session. Only a missing list
    /// means we can stop tracking the pointer-driven expansion.
    func rows() -> [DesktopSpaceRow]? {
        guard AXIsProcessTrusted() else { return nil }
        let lists = lists()
        guard !lists.isEmpty else { return nil }
        return lists.compactMap { list in
            guard let bar = DesktopAX.frame(list), bar.height >= 80 else { return nil }
            let buttons = DesktopAX.children(list)
            let frames = buttons.compactMap(DesktopAX.frame)
            guard frames.count == buttons.count else { return nil }
            return DesktopSpaceRow(bar: bar, items: frames)
        }
    }
}

enum DesktopLabelTracking {
    case idle, starting, tracking

    mutating func transition() {
        if self == .idle {
            self = .starting
        }
    }

    mutating func nextDelay(for rows: [DesktopSpaceRow]?) -> Duration? {
        if let rows {
            self = .tracking
            return .milliseconds(rows.isEmpty ? 160 : 80)
        }
        switch self {
        case .idle:
            return nil
        case .starting:
            // An entry signal can race the creation of the AX tree.
            self = .idle
            return .milliseconds(100)
        case .tracking:
            // A late transition signal alone is not a second exit.
            self = .idle
            return nil
        }
    }
}
