import AppKit
@testable import Jarvis
import SwiftUI
import XCTest

@MainActor
final class SidebarNavigationTests: XCTestCase {
    func testToolClicksAndHoldToReorderWithUptimeTimestamps() async throws {
        _ = NSApplication.shared
        let suite = "jarvis-sidebar-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var selections: [AppSection] = []
        let sidebar = JarvisSidebarNavigation(
            selection: Binding(get: { .home }, set: { selections.append($0) }),
            showSearch: {}
        ).defaultAppStorage(defaults)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: JarvisMetrics.sidebarWidth, height: 560),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: sidebar)
        window.contentView = view
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(150))

        func send(_ type: NSEvent.EventType, row: Int, at timestamp: TimeInterval) throws {
            // Search field, top inset, then the pinned home row before the sortable tools.
            let stride = JarvisMetrics.sidebarRowHeight + JarvisMetrics.sidebarItemSpacing
            let y = 46 + 6 + JarvisMetrics.sidebarRowHeight / 2 + CGFloat(row + 1) * stride
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: NSPoint(x: view.bounds.midX, y: view.bounds.height - y),
                modifierFlags: [], timestamp: timestamp, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            ))
            window.sendEvent(event)
        }

        // At these uptimes, subtracting the start from start + 0.35 rounds in opposite directions.
        for (row, item) in SidebarOrder.items.enumerated() {
            let start = (row < 5 ? 200_000.0 : 430_000.0) + Double(row)
            try send(.leftMouseDown, row: row, at: start)
            try await Task.sleep(for: .milliseconds(65))
            try send(.leftMouseUp, row: row, at: start + 0.065)
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertEqual(selections.last, item)
        }
        XCTAssertEqual(selections, SidebarOrder.items)
        XCTAssertNil(defaults.string(forKey: "sidebar.order.v1"))

        try send(.leftMouseDown, row: 0, at: 430_010)
        try await Task.sleep(for: .milliseconds(450))
        try send(.leftMouseDragged, row: 2, at: 430_010.45)
        try send(.leftMouseUp, row: 2, at: 430_010.5)
        let saved = try XCTUnwrap(defaults.string(forKey: "sidebar.order.v1"))
        XCTAssertEqual(SidebarOrder.resolve(saved), SidebarOrder.moving(.aiConversation, in: SidebarOrder.items, by: 2))
        XCTAssertEqual(selections, SidebarOrder.items)
    }
}
