import AppKit
@testable import Jarvis
import XCTest

@MainActor
final class WindowDragExternalWindowTests: XCTestCase {
    func testIndependentAppIsDetectedWithoutResolvingAXDuringDrag() async throws {
        let fixture = try await fixtureWindow()
        let pointer = CGPoint(x: fixture.midX, y: fixture.maxY - 15)
        let target = try XCTUnwrap(WindowDragTarget.capture(at: pointer, eventWindow: nil))
        XCTAssertNil(target.nativeWindow)
        XCTAssertNil(target.accessibilityWindow, "AX must be deferred until mouse-up")
        XCTAssertEqual(try XCTUnwrap(target.frame), fixture)
    }

    func testMissingPermissionRequestsAuthorizationInsteadOfSilentlyFailing() async throws {
        guard !JarvisPrivacyPermissionAccess.isAccessibilityTrusted() else {
            throw XCTSkip("This regression specifically exercises an untrusted process")
        }
        let fixture = try await fixtureWindow()
        let target = try XCTUnwrap(WindowDragTarget.capture(
            at: CGPoint(x: fixture.midX, y: fixture.maxY - 15), eventWindow: nil
        ))
        var permissionRequests = 0
        var feedback = ""
        let controller = WindowLayoutController { feedback = $0 }
        controller.onAccessibilityRequired = { permissionRequests += 1 }
        try controller.apply(.halfRight, to: target, on: XCTUnwrap(NSScreen.main))
        XCTAssertEqual(permissionRequests, 1)
        XCTAssertTrue(feedback.contains("辅助功能权限"))
        XCTAssertEqual(try XCTUnwrap(target.frame), fixture)
    }

    func testPresetsOnIndependentApp() async throws {
        guard JarvisPrivacyPermissionAccess.isAccessibilityTrusted() else {
            throw XCTSkip("Window resizing requires Accessibility")
        }
        let initial = try await fixtureWindow()
        let pid = try XCTUnwrap(ProcessInfo.processInfo.environment["JARVIS_WINDOW_LAYOUT_FIXTURE_PID"].flatMap(pid_t.init))
        let app = try XCTUnwrap(NSRunningApplication(processIdentifier: pid))
        guard app.bundleIdentifier == "com.jarvis.window-layout-fixture" else { return XCTFail("Unexpected test process") }
        let controller = WindowLayoutController { XCTFail($0) }
        let picker = WindowLayoutPickerController(
            layoutController: controller, overlay: WindowSnapOverlayController(animationsEnabled: false)
        )
        defer { picker.cancel() }
        for screen in NSScreen.screens {
            for placement in WindowSnapPlacement.allCases {
                for usePicker in [false, true] {
                    let focused = try XCTUnwrap(WindowDragTarget.captureFocusedWindow(of: app))
                    try await reset(focused, to: initial)
                    let fixture = try await fixtureWindow()
                    XCTAssertEqual(fixture.size, initial.size)
                    let expected = placement.frame(in: WindowLayoutScreenArea.visibleFrame(for: screen))
                    if usePicker {
                        let target = try XCTUnwrap(WindowDragTarget.captureFocusedWindow(of: app))
                        picker.present(target: target, on: screen)
                        let geometry = try XCTUnwrap(picker.overlay.geometry)
                        let cell = geometry.localRect(for: placement)
                        let point = CGPoint(x: geometry.frame.minX + cell.midX, y: geometry.frame.minY + cell.midY)
                        picker.mouseDown(at: point)
                        picker.mouseUp(at: point)
                    } else {
                        let point = CGPoint(x: fixture.midX, y: fixture.maxY - 15)
                        let target = try XCTUnwrap(WindowDragTarget.capture(at: point, eventWindow: nil))
                        guard target.processIdentifier == pid else { return XCTFail("Unexpected drag target") }
                        controller.apply(placement, to: target, on: screen)
                    }
                    let pending = try XCTUnwrap(controller.pendingLayout)
                    await pending.value
                    let actual = try await fixtureWindow()
                    let context = "\(placement.rawValue) picker=\(usePicker) expected=\(expected) actual=\(actual)"
                    XCTAssertEqual(actual.minX, expected.minX, accuracy: 1, context)
                    XCTAssertEqual(actual.minY, expected.minY, accuracy: 1, context)
                    XCTAssertEqual(actual.width, expected.width, accuracy: 1, context)
                    XCTAssertEqual(actual.height, expected.height, accuracy: 1, context)
                }
            }
        }
    }

    private func reset(_ target: WindowDragTarget, to initial: CGRect) async throws {
        let window = try XCTUnwrap(target.accessibilityWindow)
        var point = WindowLayoutCoordinates.flipped(initial, primaryDisplayTop: NSScreen.screens.first?.frame.maxY ?? 0).origin
        var size = initial.size
        let origin = try XCTUnwrap(AXValueCreate(.cgPoint, &point))
        let dimensions = try XCTUnwrap(AXValueCreate(.cgSize, &size))
        for _ in 0 ..< 3 {
            XCTAssertEqual(AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, origin), .success)
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertEqual(AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, dimensions), .success)
            try await Task.sleep(for: .milliseconds(50))
            if target.frame?.size == initial.size {
                return
            }
        }
    }

    private func fixtureWindow() async throws -> CGRect {
        _ = NSApplication.shared
        guard let raw = ProcessInfo.processInfo.environment["JARVIS_WINDOW_LAYOUT_FIXTURE_PID"],
              let processID = Int(raw)
        else {
            throw XCTSkip("Run script/test_window_layout_external.sh for cross-process tests")
        }
        for _ in 0 ..< 30 {
            let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
            if let info = list.first(where: { ($0[kCGWindowOwnerPID as String] as? Int) == processID }),
               let windowID = info[kCGWindowNumber as String] as? Int,
               let bounds = info[kCGWindowBounds as String] as? NSDictionary,
               let rect = CGRect(dictionaryRepresentation: bounds)
            {
                let frame = WindowLayoutCoordinates.flipped(rect, primaryDisplayTop: NSScreen.screens.first?.frame.maxY ?? 0)
                let point = CGPoint(x: frame.midX, y: frame.maxY - 15)
                if NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == windowID {
                    return frame
                }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("Fixture did not expose an unobstructed window")
        throw NSError(domain: "WindowLayoutFixture", code: 1)
    }
}
