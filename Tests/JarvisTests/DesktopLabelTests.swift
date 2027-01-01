import AppKit
@testable import Jarvis
import XCTest

final class DesktopLabelTests: XCTestCase {
    private let screen = DesktopDisplay(
        uuid: "display-a", bounds: CGRect(x: 0, y: 0, width: 2560, height: 1440)
    )

    func inventory(_ uuids: [String]) -> [DesktopSpace] {
        let slots: [[String: Any]] = uuids.enumerated().map { index, uuid in
            ["uuid": uuid, "type": uuid == "fullscreen" ? 4 : 0, "ManagedSpaceID": UInt64(index + 1)]
        }
        return DesktopSpaceSystem.decode([
            ["Display Identifier": "Main", "Current Space": ["ManagedSpaceID": UInt64(2)], "Spaces": slots]
        ], displays: [screen])
    }

    func testReorderInsertAndRemoveDoNotMoveLabelsToOtherDesktops() {
        let labels = ["": "默认", "a": "开发", "b": "资料"]
        let before = inventory(["", "a", "b"])
        XCTAssertEqual(before.map { labels[$0.id] }, ["默认", "开发", "资料"])
        let after = inventory(["b", "", "new"])
        XCTAssertEqual(after.map { labels[$0.id] }, ["资料", "默认", nil])
        XCTAssertEqual(after.map(\.number), [1, 2, 3])
    }

    func testDuplicateIdentityFailsClosed() {
        XCTAssertTrue(inventory(["", "", "a"]).isEmpty)
        XCTAssertTrue(inventory(["a", "a"]).isEmpty)
    }

    func testFullscreenPreservesThumbnailIndexAndDoesNotBecomeDesktop() throws {
        let spaces = inventory(["", "fullscreen", "a"])
        XCTAssertEqual(spaces.map(\.id), ["", "a"])
        XCTAssertEqual(spaces.map(\.slot), [0, 2])
        let row = DesktopSpaceRow(
            bar: CGRect(x: 0, y: 0, width: 2560, height: 146),
            items: [1088, 1280, 1472].map { CGRect(x: $0, y: 77.5, width: 190, height: 129) }
        )
        let last = try XCTUnwrap(spaces.last)
        let frame = try XCTUnwrap(row.labelFrame(for: last, primaryHeight: 1440))
        XCTAssertEqual(frame.midX, 1472)
        XCTAssertEqual(frame.minY, 1326)
        let mismatch = DesktopSpaceRow(bar: row.bar, items: Array(row.items.prefix(2)))
        XCTAssertNil(mismatch.labelFrame(for: last, primaryHeight: 1440))
        let collapsed = DesktopSpaceRow(bar: CGRect(x: 0, y: 0, width: 2560, height: 40), items: row.items)
        XCTAssertNil(collapsed.labelFrame(for: last, primaryHeight: 1440))
    }

    func testLabelTrackingStaysIdleAfterInitialCheckAndBoundsEarlyEventRetry() {
        var tracking = DesktopLabelTracking.idle
        XCTAssertNil(tracking.nextDelay(for: nil))
        tracking.transition()
        tracking.transition()
        XCTAssertEqual(tracking.nextDelay(for: nil), .milliseconds(100))
        XCTAssertNil(tracking.nextDelay(for: nil))
    }

    func testLabelTrackingContinuesThroughCollapseAndStopsOnExit() {
        let row = DesktopSpaceRow(bar: screen.bounds, items: [])
        var tracking = DesktopLabelTracking.idle
        tracking.transition()
        XCTAssertEqual(tracking.nextDelay(for: []), .milliseconds(160))
        XCTAssertEqual(tracking.nextDelay(for: [row]), .milliseconds(80))
        XCTAssertEqual(tracking.nextDelay(for: []), .milliseconds(160))
        tracking.transition()
        XCTAssertNil(tracking.nextDelay(for: nil))
        XCTAssertEqual(tracking, .idle)
    }

    func testLabelTrackingCanStartMidSessionAndStopWithoutExitEvent() {
        var tracking = DesktopLabelTracking.idle
        XCTAssertNotNil(tracking.nextDelay(for: []))
        XCTAssertNil(tracking.nextDelay(for: nil))
        tracking.transition()
        XCTAssertNotNil(tracking.nextDelay(for: nil))
        XCTAssertNotNil(tracking.nextDelay(for: []))
        XCTAssertNil(tracking.nextDelay(for: nil))
    }

    func testDifferentScreenOriginsKeepRowsSeparate() throws {
        let second = DesktopDisplay(uuid: "other", bounds: CGRect(x: 2560, y: -76, width: 1440, height: 2560))
        let space = DesktopSpace(id: "other-space", number: 6, display: second, slot: 0, slotCount: 1)
        let row = DesktopSpaceRow(
            bar: CGRect(x: 2560, y: -76, width: 1440, height: 146),
            items: [CGRect(x: 3280, y: 1.5, width: 81, height: 129)]
        )
        XCTAssertNil(try row.labelFrame(for: XCTUnwrap(inventory([""]).first), primaryHeight: 1440))
        XCTAssertEqual(row.labelFrame(for: space, primaryHeight: 1440)?.minY, 1402)
    }

    func testLabelsWaitForAllDisplaysToFinishExpanding() {
        let first = DesktopThumbnail(id: 1, frame: CGRect(x: 801, y: 13, width: 190, height: 129))
        let second = DesktopThumbnail(id: 2, frame: CGRect(x: 3220, y: -63, width: 81, height: 129))
        let rows = [
            DesktopSpaceRow(bar: CGRect(x: 0, y: 0, width: 2560, height: 146), items: [first.frame]),
            DesktopSpaceRow(bar: CGRect(x: 2560, y: -76, width: 1440, height: 146), items: [second.frame])
        ]
        let halfway = DesktopThumbnail(id: 2, frame: second.frame.offsetBy(dx: 0, dy: -38))
        var readiness = DesktopLabelReadiness()
        XCTAssertFalse(readiness.isStable([first], rows: rows))
        XCTAssertFalse(readiness.isStable([first], rows: rows))
        XCTAssertFalse(readiness.isStable([first, halfway], rows: rows))
        XCTAssertFalse(readiness.isStable([first, halfway], rows: rows))
        XCTAssertFalse(readiness.isStable([first, second], rows: rows))
        XCTAssertTrue(readiness.isStable([second, first], rows: rows))
        XCTAssertFalse(readiness.isStable([first, second, first], rows: rows))
        XCTAssertFalse(readiness.isStable([first, second], rows: rows))
        XCTAssertTrue(readiness.isStable([first, second], rows: rows))
        XCTAssertFalse(readiness.isStable([first, second], rows: []))
    }

    func testUnavailablePresentationWindowsStillRequireASecondCheck() {
        let row = DesktopSpaceRow(bar: CGRect(x: 0, y: 0, width: 2560, height: 146), items: [screen.bounds])
        var readiness = DesktopLabelReadiness()
        XCTAssertFalse(readiness.isStable([], rows: [row]))
        XCTAssertTrue(readiness.isStable([], rows: [row]))
        XCTAssertFalse(readiness.isStable([], rows: []))
    }

    func testPresentationFramesSeparateDisplaysAndPreserveFullscreenSlots() throws {
        let primary = inventory(["first", "fullscreen", "last"])
        let portrait = DesktopSpace(
            id: "portrait", number: 3,
            display: DesktopDisplay(uuid: "portrait", bounds: CGRect(x: 2560, y: -76, width: 1440, height: 2560)),
            slot: 0, slotCount: 1
        )
        let thumbnails = [
            DesktopThumbnail(id: 3, frame: CGRect(x: 1377, y: 13, width: 190, height: 129)),
            DesktopThumbnail(id: 2, frame: CGRect(x: 1185, y: 13, width: 190, height: 129)),
            DesktopThumbnail(id: 4, frame: CGRect(x: 3220, y: -63, width: 81, height: 129)),
            DesktopThumbnail(id: 1, frame: CGRect(x: 993, y: 13, width: 190, height: 129))
        ]
        let frames = DesktopThumbnail.rowsByDisplay(thumbnails, for: primary + [portrait])
        let mainRow = try XCTUnwrap(frames[screen.uuid])
        XCTAssertEqual(mainRow, [thumbnails[3].frame, thumbnails[1].frame, thumbnails[0].frame])
        let last = try XCTUnwrap(primary.last)
        XCTAssertEqual(DesktopSpaceRow.settledLabelFrame(mainRow, for: last, primaryHeight: 1440)?.midX, thumbnails[0].frame.midX)
        let portraitRow = try XCTUnwrap(frames[portrait.display.uuid])
        let label = try XCTUnwrap(DesktopSpaceRow.settledLabelFrame(portraitRow, for: portrait, primaryHeight: 1440))
        XCTAssertEqual(label.minY, 1402)
        let partial = DesktopThumbnail.rowsByDisplay(Array(thumbnails.dropFirst()), for: primary + [portrait])
        XCTAssertEqual(partial, [portrait.display.uuid: [thumbnails[2].frame]])
    }

    private func isolatedStore() throws -> (UserDefaults, String) {
        let suite = "DesktopLabelTests.\(UUID().uuidString)"
        return try (XCTUnwrap(UserDefaults(suiteName: suite)), suite)
    }

    func testLegacyNamesSurviveWithoutColorsOrAssignmentData() throws {
        let (defaults, suite) = try isolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = #"{"labels":{"":{"name":"沟通","color":"blue"},"a":{"name":"开发","color":"rose"}},"assigned":{"other":"a"},"history":{},"showsLabels":false}"#
        defaults.set(Data(old.utf8), forKey: "desktop-spaces.v1")
        var store = DesktopLabelStore(defaults: defaults)
        store.update(["", "a"])
        XCTAssertEqual(store.labels[""]?.name, "沟通")
        XCTAssertEqual(store.labels["a"]?.name, "开发")
        store.rename("a", to: "  会议  ")
        let reloaded = DesktopLabelStore(defaults: defaults)
        XCTAssertEqual(reloaded.labels["a"]?.name, "会议")
        let saved = try XCTUnwrap(defaults.data(forKey: "desktop-labels.v1"))
        XCTAssertEqual(try JSONDecoder().decode([String: DesktopLabel].self, from: saved), reloaded.labels)
        XCTAssertEqual(defaults.data(forKey: "desktop-spaces.v1"), Data(old.utf8))
    }

    func testRenameIsBoundToIdentityAndClearingRestoresCurrentNumber() throws {
        let (defaults, suite) = try isolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        var store = DesktopLabelStore(defaults: defaults)
        store.update(["", "second"])
        store.rename("second", to: String(repeating: "中文", count: 15))
        XCTAssertEqual(store.labels["second"]?.title.count, 20)
        store.update(["second", ""])
        let first = try XCTUnwrap(inventory(["second", ""]).first)
        store.rename("second", to: "   ")
        XCTAssertEqual(store.labels["second"]?.displayName(for: first), "桌面 1")
        store.update([""])
        store.rename("second", to: "已移除")
        XCTAssertEqual(store.labels["second"]?.title, "")
    }

    func testExistingColoredLabelsKeepNamesAndSaveWithoutColors() throws {
        let (defaults, suite) = try isolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "desktop-labels.v1"
        let old = #"{"a":{"name":"设计","color":"blue"},"b":{"name":"开发","color":"rose"}}"#
        defaults.set(Data(old.utf8), forKey: key)
        var store = DesktopLabelStore(defaults: defaults)
        store.update(["b", "a", "new"])
        XCTAssertEqual(store.labels["a"]?.name, "设计")
        XCTAssertEqual(store.labels["b"]?.name, "开发")
        XCTAssertEqual(store.labels["new"]?.name, "")
        store.rename("b", to: "工作")
        let data = try XCTUnwrap(defaults.data(forKey: key))
        let saved = try JSONDecoder().decode([String: [String: String]].self, from: data)
        XCTAssertEqual(saved["a"], ["name": "设计"])
        XCTAssertEqual(saved["b"], ["name": "工作"])
    }

    @MainActor
    func testPortraitBadgeCanExtendPastThumbnailAtFullFontSize() throws {
        let portrait = DesktopDisplay(uuid: "portrait", bounds: CGRect(x: 2560, y: -76, width: 1440, height: 2560))
        let space = DesktopSpace(id: "a", number: 6, display: portrait, slot: 0, slotCount: 1)
        let thumbnail = CGRect(x: 3220, y: -63, width: 81, height: 129)
        let row = DesktopSpaceRow(bar: CGRect(x: 2560, y: -76, width: 1440, height: 146), items: [thumbnail])
        let settled = try XCTUnwrap(DesktopSpaceRow.settledLabelFrame([thumbnail], for: space, primaryHeight: 1440))
        let fallback = try XCTUnwrap(row.labelFrame(for: space, primaryHeight: 1440))
        XCTAssertEqual(settled, fallback)
        let longTitle = String(repeating: "桌面", count: 10)
        for title in ["Grok Bot", "桌面 12", "项目管理组", longTitle] {
            let glass = DesktopLabelBadge(title: title, bounds: settled).makeView(relativeTo: .zero)
            XCTAssertEqual(glass.frame.midX, thumbnail.midX)
            if title == longTitle {
                XCTAssertGreaterThan(glass.frame.width, 146)
            }
            let text = try XCTUnwrap(glass.contentView?.subviews.first as? NSTextField)
            let cell = try XCTUnwrap(text.cell)
            XCTAssertGreaterThanOrEqual(text.frame.width, ceil(cell.cellSize.width))
            XCTAssertEqual(text.font?.pointSize, 13)
        }
    }

    func testPortraitLabelsLeaveAGapBetweenSlotsAndAtScreenEdges() throws {
        let portrait = DesktopDisplay(uuid: "portrait", bounds: CGRect(x: 2560, y: -76, width: 1440, height: 2560))
        let frames = [2560, 2643, 2726].map { CGRect(x: $0, y: -63, width: 81, height: 129) }
        let row = DesktopSpaceRow(
            bar: CGRect(x: 2560, y: -76, width: 1440, height: 146),
            items: frames.map { $0.offsetBy(dx: $0.width / 2, dy: $0.height / 2) }
        )
        let labels = try frames.indices.map { index in
            let space = DesktopSpace(id: String(index), number: index + 1, display: portrait, slot: index, slotCount: frames.count)
            let label = try XCTUnwrap(DesktopSpaceRow.settledLabelFrame(frames, for: space, primaryHeight: 1440))
            XCTAssertEqual(row.labelFrame(for: space, primaryHeight: 1440), label)
            XCTAssertEqual(label.midX, frames[index].midX)
            return label
        }
        XCTAssertGreaterThan(labels[0].minX, portrait.bounds.minX)
        XCTAssertLessThan(labels[0].maxX, labels[1].minX)
        XCTAssertLessThan(labels[1].maxX, labels[2].minX)
    }

    @MainActor
    func testGlassLabelIsCenteredAndTruncatesOnPortraitDisplay() throws {
        let bounds = CGRect(x: 3232, y: 1402, width: 57, height: 24)
        let origin = CGPoint(x: 2560, y: 1356)
        let badge = DesktopLabelBadge(title: "很长的桌面标签名称", bounds: bounds)
        let glass = badge.makeView(relativeTo: origin)
        XCTAssertEqual(glass.style, .regular)
        XCTAssertNil(glass.tintColor)
        XCTAssertEqual(glass.cornerRadius, bounds.height / 2)
        XCTAssertEqual(glass.frame, bounds.offsetBy(dx: -origin.x, dy: -origin.y))
        let text = try XCTUnwrap(glass.contentView?.subviews.first as? NSTextField)
        XCTAssertEqual(text.font?.pointSize, 13)
        XCTAssertEqual(text.stringValue, badge.title)
        XCTAssertEqual(text.frame.midX, glass.bounds.midX)
        XCTAssertEqual(text.frame.midY, glass.bounds.midY)
        XCTAssertEqual(text.maximumNumberOfLines, 1)
        XCTAssertEqual(text.lineBreakMode, .byTruncatingTail)
    }
}
