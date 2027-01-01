import AppKit
@testable import Jarvis
import XCTest

@MainActor
final class MenuBarConfigurationTests: XCTestCase {
    func testApplicationUsesRegularPolicySoTheDockIconRemainsVisible() {
        XCTAssertEqual(JarvisApplicationPresentation.activationPolicy, .regular)
    }

    func testClosingLastWindowKeepsTheMenuBarApplicationRunning() {
        XCTAssertFalse(JarvisApplicationPresentation.terminateAfterLastWindowClosed)
    }

    func testConfiguredMenuItemsHaveExplicitControllerTargets() {
        let controller = JarvisMenuBarController()
        let menu = controller.configuredMenuForTesting()
        let actionableItems = menu.items.filter { !$0.isSeparatorItem }

        XCTAssertEqual(actionableItems.count, 7)
        XCTAssertFalse(actionableItems.contains { $0.title.contains("\u{63a7}\u{5236}\u{6761}") })
        for item in actionableItems {
            XCTAssertNotNil(item.action, item.title)
            XCTAssertIdentical(item.target, controller, item.title)
            XCTAssertTrue(item.isEnabled, item.title)
        }
    }

    func testSpeedToggleIsOnByDefaultAndPersists() throws {
        let suite = "menu-speed-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = JarvisMenuBarController(defaults: defaults)
        let menu = controller.configuredMenuForTesting()
        let item = try XCTUnwrap(menu.item(withTitle: "在菜单栏显示网速"))
        XCTAssertEqual(item.state, .on)
        _ = try controller.perform(XCTUnwrap(item.action))
        XCTAssertEqual(item.state, .off)
        let restored = JarvisMenuBarController(defaults: defaults).configuredMenuForTesting()
        XCTAssertEqual(restored.item(withTitle: item.title)?.state, .off)
        _ = try controller.perform(XCTUnwrap(item.action))
        XCTAssertEqual(item.state, .on)
    }

    func testNetworkSpeedUsesDecimalBitsAndStableTemplateWidth() {
        let slow = MenuBarNetworkSpeed(NetworkRates(upload: 400_000, download: 14000))
        let fast = MenuBarNetworkSpeed(NetworkRates(upload: 125_000_000, download: 0))
        XCTAssertEqual(slow.upload, "3.2 Mbps")
        XCTAssertEqual(slow.download, "112.0 Kbps")
        XCTAssertEqual(fast.upload, "1.0 Gbps")
        XCTAssertEqual(fast.download, "0.0 Kbps")
        let image = JarvisMenuBarController.makeMenuBarIcon(speed: slow)
        XCTAssertTrue(image.isTemplate)
        XCTAssertEqual(image.size.height, JarvisMenuBarController.makeMenuBarIcon().size.height)
        XCTAssertGreaterThan(image.size.width, JarvisMenuBarController.menuBarIconPointSize.width)
        XCTAssertEqual(image.size, JarvisMenuBarController.makeMenuBarIcon(speed: fast).size)
    }

    func testWindowLayoutHasOneF5MenuItemInsteadOfIndividualBindings() throws {
        let controller = JarvisMenuBarController()
        let menu = controller.configuredMenuForTesting()
        let item = try XCTUnwrap(menu.items.first { $0.title == "窗口布局…" })
        XCTAssertEqual(item.keyEquivalent, ScreenshotShortcut.windowLayoutDefault.menuKeyEquivalent)
        XCTAssertEqual(item.keyEquivalentModifierMask, [])
        XCTAssertFalse(menu.items.contains { item in WindowSnapPlacement.allCases.contains { $0.title == item.title } })
    }

    func testScreenRecordingMenuUsesF2() throws {
        let controller = JarvisMenuBarController()
        let menu = controller.configuredMenuForTesting()
        let item = try XCTUnwrap(menu.items.first { $0.title == "屏幕录制…" })
        XCTAssertEqual(item.keyEquivalent, ScreenshotShortcut.screenRecordingDefault.menuKeyEquivalent)
        XCTAssertEqual(item.keyEquivalentModifierMask, [])
    }

    func testStatusItemUsesStableNamespacedAutosaveName() {
        let autosaveName = JarvisMenuBarController.menuBarAutosaveName

        XCTAssertEqual(
            autosaveName,
            "\(JarvisAppIdentity.bundleIdentifier).primary-status-item"
        )
    }

    func testMenuBarVectorRendersAnAlphaMaskAtStatusItemSize() throws {
        let image = JarvisMenuBarController.makeMenuBarIcon()
        let pixels = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let bitmap = NSBitmapImageRep(cgImage: pixels)
        var filled = 0
        for y in 0 ..< bitmap.pixelsHigh {
            for x in 0 ..< bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
                filled += 1
            }
        }
        let coverage = Double(filled) / Double(pixels.width * pixels.height)
        XCTAssertTrue((0.2 ... 0.8).contains(coverage))
    }

    func testMenuBarUsesVectorMascotIconWithAccessibleTitle() {
        let image = JarvisMenuBarController.makeMenuBarIcon()

        XCTAssertTrue(image.isTemplate)
        XCTAssertEqual(image.size, JarvisMenuBarController.menuBarIconPointSize)
        XCTAssertEqual(image.size.height, 22)
        XCTAssertEqual(
            JarvisMenuBarController.menuBarTitle,
            "JARVIS"
        )
    }
}
