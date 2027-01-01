@testable import Jarvis
import XCTest

final class QuickNavigationTests: XCTestCase {
    func testEveryToolAndSettingsPageIsReachableOnce() {
        let results = QuickDestination.results(for: "", recentTools: [.windowLayout, .resume])
        XCTAssertEqual(Set(results.map(\.id)).count, results.count)
        XCTAssertEqual(Set(results.compactMap(\.section.skill)), Set(SkillID.allCases))
        XCTAssertEqual(Set(results.compactMap(\.settings)), Set(SettingsSection.allCases))
        XCTAssertEqual(results.prefix(2).map(\.section), [.skill(.windowLayout), .skill(.resume)])
        XCTAssertEqual(results.count, SkillID.allCases.count + SettingsSection.allCases.count + 3)
    }

    func testSearchIgnoresCaseAndWhitespaceAndUnderstandsAliases() {
        XCTAssertEqual(QuickDestination.results(for: "  录屏 ", recentTools: []).first?.section, .skill(.screenRecording))
        XCTAssertEqual(QuickDestination.results(for: " KJJ ", recentTools: []).first?.settings, .shortcuts)
        XCTAssertEqual(QuickDestination.results(for: "设置 主题", recentTools: []).first?.settings, .appearance)
        XCTAssertEqual(QuickDestination.results(for: "窗口布局", recentTools: []).first?.section, .skill(.windowLayout))
        XCTAssertEqual(QuickDestination.results(for: "屏幕录制", recentTools: []).first?.section, .skill(.screenRecording))
        XCTAssertTrue(QuickDestination.results(for: "找不到此页面", recentTools: []).isEmpty)
    }

    func testSettingsSearchFindsControlsByNameAndPreservesDefaultOrder() {
        XCTAssertEqual(SettingsSection.matching("  "), SettingsSection.allCases)
        XCTAssertEqual(SettingsSection.matching("强调色"), [.appearance])
        XCTAssertEqual(SettingsSection.matching("剪贴板 敏感"), [.privacyCache])
        XCTAssertEqual(SettingsSection.matching("kjj"), [.shortcuts])
        XCTAssertEqual(SettingsSection.matching("窗口拖拽"), [.general])
        XCTAssertEqual(SettingsSection.matching("调度中心标签"), [.desktopLabels])
        XCTAssertEqual(SettingsSection.matching("桌面标签"), [.desktopLabels])
        XCTAssertEqual(QuickDestination.results(for: "mission control", recentTools: []).first?.settings, .desktopLabels)
        XCTAssertEqual(SettingsSection.matching("不存在"), [])
    }

    func testSidebarShortPressToleratesSlightMovement() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var press = SidebarPress(item: .entertainment, start: start)
        press.update(at: start.addingTimeInterval(0.1), translation: CGSize(width: 3, height: 4))
        XCTAssertFalse(press.isCancelled)
        XCTAssertFalse(press.isDragging)
    }

    func testSidebarHoldLiftsBeforeMovingAndTracksVerticalDistance() {
        // At this uptime, subtracting start from the deadline rounds below 0.35.
        let start = Date(timeIntervalSinceReferenceDate: 430_000)
        var press = SidebarPress(item: .entertainment, start: start)
        press.update(at: start.addingTimeInterval(0.35), translation: .zero)
        XCTAssertTrue(press.isDragging)
        XCTAssertEqual(press.translation, 0)
        press.update(at: start.addingTimeInterval(0.5), translation: CGSize(width: 13, height: -72))
        XCTAssertEqual(press.translation, -72)
    }

    func testSidebarEarlyDragCancelsBothSelectionAndReordering() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var press = SidebarPress(item: .entertainment, start: start)
        press.update(at: start.addingTimeInterval(0.1), translation: CGSize(width: 0, height: 13))
        press.update(at: start.addingTimeInterval(0.6), translation: .zero)
        XCTAssertTrue(press.isCancelled)
        XCTAssertFalse(press.isDragging)
    }

    func testSidebarReorderingRestoresSavedPositionsAndKeepsAllItems() {
        let items = SidebarOrder.items
        let first = SidebarOrder.moving(.entertainment, in: items, by: -20)
        XCTAssertEqual(first.first, .entertainment)
        XCTAssertEqual(SidebarOrder.moving(.entertainment, in: first, by: 20), items)
        XCTAssertEqual(SidebarOrder.resolve(first.map(\.id).joined(separator: ",")), first)
        XCTAssertEqual(SidebarOrder.resolve("entertainment,removed,entertainment,home"), first)
        XCTAssertEqual(SidebarOrder.resolve(""), items)
        XCTAssertEqual(Set(items.compactMap(\.skill)), Set(SkillID.sidebarCases))
    }
}
