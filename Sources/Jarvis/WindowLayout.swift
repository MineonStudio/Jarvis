import AppKit
import ApplicationServices

@MainActor
enum WindowLayoutScreenArea {
    static func visibleFrame(for screen: NSScreen) -> NSRect {
        safeVisibleFrame(
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            dockFrame: dockFrame(on: screen)
        )
    }

    static func safeVisibleFrame(
        screenFrame: NSRect,
        visibleFrame: NSRect,
        dockFrame: NSRect?
    ) -> NSRect {
        var safeFrame = visibleFrame.intersection(screenFrame)
        guard let dockFrame,
              !dockFrame.isNull,
              !dockFrame.isEmpty
        else {
            return safeFrame
        }

        let dock = dockFrame.intersection(screenFrame)
        guard !dock.isNull, !dock.isEmpty else { return safeFrame }

        let isBottomDock = dock.width >= screenFrame.width * 0.65
            && dock.height < screenFrame.height * 0.5
            && dock.minY <= screenFrame.minY + screenFrame.height * 0.25
        if isBottomDock {
            let safeMaxY = min(safeFrame.maxY, screenFrame.maxY)
            let safeMinY = max(safeFrame.minY, dock.maxY)
            safeFrame = NSRect(
                x: safeFrame.minX,
                y: safeMinY,
                width: safeFrame.width,
                height: max(0, safeMaxY - safeMinY)
            )
            return safeFrame
        }

        let isLeftDock = dock.height >= screenFrame.height * 0.65
            && dock.width < screenFrame.width * 0.5
            && dock.minX <= screenFrame.minX + screenFrame.width * 0.25
        if isLeftDock {
            let safeMaxX = min(safeFrame.maxX, screenFrame.maxX)
            let safeMinX = max(safeFrame.minX, dock.maxX)
            safeFrame = NSRect(
                x: safeMinX,
                y: safeFrame.minY,
                width: max(0, safeMaxX - safeMinX),
                height: safeFrame.height
            )
            return safeFrame
        }

        let isRightDock = dock.height >= screenFrame.height * 0.65
            && dock.width < screenFrame.width * 0.5
            && dock.maxX >= screenFrame.maxX - screenFrame.width * 0.25
        if isRightDock {
            let safeMinX = max(safeFrame.minX, screenFrame.minX)
            let safeMaxX = min(safeFrame.maxX, dock.minX)
            safeFrame = NSRect(
                x: safeMinX,
                y: safeFrame.minY,
                width: max(0, safeMaxX - safeMinX),
                height: safeFrame.height
            )
        }
        return safeFrame
    }

    private static func dockFrame(on screen: NSScreen) -> NSRect? {
        guard let windowInfoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }

        let desktopTop = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        var bestFrame: NSRect?
        var bestArea: CGFloat = 0

        for info in windowInfoList {
            let ownerName = (info[kCGWindowOwnerName as String] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard ownerName == "dock" || ownerName == "程序坞",
                  let boundsValue = info[kCGWindowBounds as String] as? NSDictionary,
                  let quartzBounds = CGRect(dictionaryRepresentation: boundsValue)
            else {
                continue
            }

            let appKitFrame = NSRect(
                x: quartzBounds.minX,
                y: desktopTop - quartzBounds.maxY,
                width: quartzBounds.width,
                height: quartzBounds.height
            )
            let intersection = appKitFrame.intersection(screen.frame)
            let area = intersection.width * intersection.height
            if area > bestArea {
                bestArea = area
                bestFrame = intersection
            }
        }

        return bestFrame
    }
}

@MainActor
final class WindowLayoutController {
    private let statusHandler: (String) -> Void
    var onAccessibilityRequired: (() -> Void)?

    init(statusHandler: @escaping (String) -> Void) {
        self.statusHandler = statusHandler
    }

    var isAccessibilityTrusted: Bool {
        JarvisPrivacyPermissionAccess.isAccessibilityTrusted()
    }

    @discardableResult
    func requestAccessibilityAccess() -> Bool {
        JarvisPrivacyPermissionAccess.requestAccessibilityAccess()
    }

    private var pending: [(target: WindowDragTarget, task: Task<Void, Never>)] = []
    var pendingLayout: Task<Void, Never>? {
        pending.last?.task
    }

    isolated deinit { pending.forEach { $0.task.cancel() } }

    func cancelPendingLayout(for target: WindowDragTarget) {
        pending.removeAll { request in
            guard request.target.representsSameWindow(as: target) else { return false }
            request.task.cancel()
            return true
        }
    }

    func apply(_ placement: WindowSnapPlacement, to target: WindowDragTarget, on screen: NSScreen) {
        cancelPendingLayout(for: target)
        let request = WindowLayoutRequest(screen: screen, target: target)
        switch target.resolveAccessibilityWindow() {
        case .ready:
            break
        case .permissionRequired:
            statusHandler("请先开启辅助功能权限，以调整其他应用窗口")
            onAccessibilityRequired?()
            return
        case .unavailable:
            statusHandler(JarvisFeedbackCopy.noAdjustableWindow)
            return
        }

        let bounds = WindowLayoutScreenArea.visibleFrame(for: screen)
        guard !bounds.isEmpty, let driver = Self.driver(for: target) else { return }
        let goal = placement.frame(in: bounds)
        if case let .native(setFrame) = driver, target.layoutFrame != nil {
            setFrame(goal)
        }

        let task = Task<Void, Never> { @MainActor [weak self] in
            var initial: CGRect?
            var actual: CGRect?
            let engine = WindowLayoutEngine(
                readFrame: {
                    actual = target.layoutFrame
                    if initial == nil {
                        initial = actual
                    }
                    return actual
                },
                driver: driver,
                presentedFrame: { target.nativeWindow == nil ? target.serverFrame() : nil },
                isCurrent: { request.isCurrent() }
            )
            let result = await engine.apply(placement, in: bounds)
            guard let self, !Task.isCancelled else { return }
            pending.removeAll { $0.target === target }
            JarvisLog.info(category: .window, event: "windowLayout.completed", fields: [
                "placement": placement.rawValue, "result": result.rawValue,
                "interruption": request.interruption ?? "none",
                "native": String(target.nativeWindow != nil), "expected": NSStringFromRect(goal),
                "initial": initial.map(NSStringFromRect) ?? "unavailable",
                "actual": actual.map(NSStringFromRect) ?? "unavailable"
            ])
            switch result {
            case .applied, .cancelled:
                break
            case .constrained:
                statusHandler("窗口已对齐，未达到预设尺寸")
            case .failed:
                statusHandler("未能确认窗口已按预设布局")
            }
        }
        pending.append((target, task))
    }

    private static func driver(for target: WindowDragTarget) -> WindowLayoutEngine.Driver? {
        if let window = target.nativeWindow {
            return .native { frame in
                if !JarvisMainWindowController.applyWindowLayoutFrame(frame, to: window) {
                    window.setFrame(frame, display: true, animate: false)
                }
            }
        }
        guard let window = target.accessibilityWindow else { return nil }
        let resize: (CGSize) -> Bool = { size in
            var size = size
            guard let value = AXValueCreate(.cgSize, &size) else { return false }
            return AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value) == .success
        }
        return .accessibility(move: { frame in
            var point = WindowLayoutCoordinates.flipped(
                frame, primaryDisplayTop: NSScreen.screens.first?.frame.maxY ?? 0
            ).origin
            guard let value = AXValueCreate(.cgPoint, &point) else { return false }
            return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success
        }, resize: target.supportsResizing ? resize : nil)
    }
}

/// A click in another window must not interrupt a pending resize.
@MainActor
private final class WindowLayoutRequest {
    private let target: WindowDragTarget
    private let displayID: NSNumber?
    private let frame: CGRect
    private var lastDrag = dragCount
    private(set) var interruption: String?

    init(screen: NSScreen, target: WindowDragTarget) {
        self.target = target
        displayID = Self.id(of: screen)
        frame = screen.frame
    }

    func isCurrent() -> Bool {
        guard NSScreen.screens.contains(where: { Self.id(of: $0) == displayID && $0.frame == frame }) else {
            interruption = "displayChanged"
            return false
        }
        let count = Self.dragCount
        if count != lastDrag {
            lastDrag = count
            if target.isUnderPointer() {
                interruption = "windowDrag"
                return false
            }
        }
        return true
    }

    private static var dragCount: UInt32 {
        CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDragged)
    }

    private static func id(of screen: NSScreen) -> NSNumber? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    }
}
