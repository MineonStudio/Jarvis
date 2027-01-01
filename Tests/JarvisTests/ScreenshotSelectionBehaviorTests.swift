import AppKit
import ImageIO
@testable import Jarvis
import XCTest

@MainActor
final class ScreenshotSelectionBehaviorTests: XCTestCase {
    private func makeController(sessionID: UUID) -> ScreenshotCaptureController {
        let controller = ScreenshotCaptureController()
        controller.activeSessionID = sessionID
        controller.selectionCompletionDelivered = false
        return controller
    }

    func testSelectionWindowsUseGlobalDisplayCoordinates() {
        _ = NSApplication.shared
        let frames = [
            CGRect(x: 0, y: 0, width: 2560, height: 1440),
            CGRect(x: 2560, y: -1044, width: 1440, height: 2560),
            CGRect(x: -1920, y: 360, width: 1920, height: 1080)
        ]
        for frame in frames {
            let window = SelectionOverlayWindow(covering: frame)
            defer { window.close() }
            XCTAssertEqual(window.frame, frame)
            XCTAssertEqual(window.convertToScreen(CGRect(origin: .zero, size: frame.size)), frame)
        }
    }

    func testMissingDisplayCancelsAllSelectionOverlays() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let id = UUID()
        let controller = makeController(sessionID: id)
        defer { controller.dismissSelectionWindows() }
        let png = try makePNGData(size: CGSize(width: 8, height: 6))
        let captures = [screen.frame, CGRect.zero].map { ScreenshotCapture(data: png, screenFrame: $0) }
        var failures = 0
        controller.presentSelection(frozenScreens: captures, sessionID: id) { result in
            if case .failure = result {
                failures += 1
            }
        }
        XCTAssertEqual(failures, 1)
        XCTAssertEqual(controller.sessionPhase, .idle)
        XCTAssertNil(controller.activeSessionID)
        XCTAssertTrue(controller.selectionWindows.isEmpty)
        XCTAssertFalse(controller.didPushCrosshairCursor)
    }

    /// 在空白桌面上点一下会送来一个 0×0 的选区。它不该把整场截图销毁——遮罩和
    /// 冻结帧都还在，用户只是想重新拖。
    func testTinySelectionKeepsTheSessionAlive() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let sessionID = UUID()
        let controller = makeController(sessionID: sessionID)
        var completionResult: Result<ScreenshotEditingSession, Error>?
        var completionCallCount = 0

        controller.finishSelection(
            CGRect(x: 100, y: 100, width: 0, height: 0),
            frozenScreen: ScreenshotCapture(
                data: Data(),
                screenFrame: CGRect(origin: .zero, size: screen.frame.size)
            ),
            on: screen,
            sessionID: sessionID
        ) { result in
            completionCallCount += 1
            completionResult = result
        }

        XCTAssertEqual(completionCallCount, 0, "小选区不该结束这次会话")
        XCTAssertNil(completionResult)
        XCTAssertFalse(controller.selectionCompletionDelivered, "会话应当仍是活的")
        XCTAssertEqual(controller.activeSessionID, sessionID)
    }

    /// 反过来也要成立：正常大小的选区必须照常交付，别把守卫写成永远返回。
    func testUsableSelectionStillCompletes() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let sessionID = UUID()
        let controller = makeController(sessionID: sessionID)
        var completionCallCount = 0
        var didSucceed = false

        try controller.finishSelection(
            CGRect(x: 50, y: 50, width: 300, height: 200),
            frozenScreen: ScreenshotCapture(
                data: makePNGData(size: CGSize(width: 400, height: 300)),
                screenFrame: CGRect(origin: .zero, size: screen.frame.size)
            ),
            on: screen,
            sessionID: sessionID
        ) { result in
            completionCallCount += 1
            if case .success = result {
                didSucceed = true
            }
        }

        XCTAssertEqual(completionCallCount, 1, "正常选区应当交付会话")
        XCTAssertTrue(didSucceed)
        XCTAssertTrue(controller.selectionCompletionDelivered)
    }

    private func makePNGData(size: CGSize) throws -> Data {
        let rep = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(size.width),
                pixelsHigh: Int(size.height),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
        )
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }
}

extension ScreenshotSelectionBehaviorTests {
    func testWindowClickDoesNotPresentZeroSizeMarquee() {
        let click = CGRect(x: 960, y: 540, width: 0, height: 0)
        XCTAssertNil(
            ScreenshotSelectionChrome.marqueeRect(movedRect: nil, dragRect: click, didDrag: false),
            "点选窗口时按下鼠标不该出现 0×0 框选"
        )
        XCTAssertNil(
            ScreenshotSelectionChrome.marqueeRect(movedRect: nil, dragRect: click, didDrag: true),
            "拖动标志刚置上、指针还没分开时也不该画出 0×0"
        )
        XCTAssertNil(ScreenshotSelectionChrome.dimensionText(for: click))
    }

    func testDraggedMarqueeShowsItsOwnSize() {
        let drag = CGRect(x: 40, y: 80, width: 320, height: 180)
        XCTAssertEqual(
            ScreenshotSelectionChrome.marqueeRect(movedRect: nil, dragRect: drag, didDrag: true),
            drag
        )
        XCTAssertEqual(ScreenshotSelectionChrome.dimensionText(for: drag), "320 × 180")
    }

    func testHoveredWindowSizeUsesTheWindowRect() {
        let window = CGRect(x: 120, y: 80, width: 1440, height: 900)
        XCTAssertEqual(ScreenshotSelectionChrome.dimensionText(for: window), "1440 × 900")
    }

    func testScreenshotCaptureFromCGImageHasPixelsBeforePNGEncode() throws {
        let png = try makePNGData(size: CGSize(width: 8, height: 6))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let capture = ScreenshotCapture(
            cgImage: image,
            screenFrame: CGRect(x: 0, y: 0, width: 8, height: 6)
        )

        XCTAssertTrue(capture.hasImage)
        XCTAssertNotNil(capture.cgImage)
        XCTAssertFalse(capture.data.isEmpty)
        XCTAssertNotNil(NSImage(data: capture.data))
    }
}
