import AppKit
@testable import Jarvis
import XCTest

@MainActor
final class WindowLayoutAccessibilityAdjustmentTests: XCTestCase {
    private let visibleFrame = CGRect(x: 0, y: 79, width: 2560, height: 1331)

    func testSuccessfulAXResizeClampedToMinimumHeightKeepsLowerLayoutsAboveDock() {
        for placement: WindowSnapPlacement in [.lowerLeft, .lowerRight, .halfBottom] {
            let window = LayoutAXWindow(minimumSize: CGSize(width: 800, height: 750))

            let result = apply(placement, to: window)

            XCTAssertEqual(result, .constrained)
            XCTAssertEqual(window.frame.height, 750)
            XCTAssertEqual(window.frame.minY, visibleFrame.minY, accuracy: 0.001)
            XCTAssertTrue(visibleFrame.contains(window.frame))
        }
    }

    func testSizeLimitsKeepAllLayoutsInsideAnOffsetDisplayWithSideDock() {
        let visible = CGRect(x: -1840, y: 1100, width: 1840, height: 1000)
        for placement in WindowSnapPlacement.allCases {
            let window = LayoutAXWindow(minimumSize: CGSize(width: 1100, height: 750))

            XCTAssertEqual(apply(placement, to: window, in: visible), .constrained)
            XCTAssertTrue(visible.contains(window.frame))
            if placement.unitRect.minX > 0 {
                XCTAssertEqual(window.frame.maxX, visible.maxX)
            }
        }
    }

    func testUnconstrainedResizeStillUsesExactRequestedFrame() {
        for placement in WindowSnapPlacement.allCases {
            let window = LayoutAXWindow()

            XCTAssertEqual(apply(placement, to: window), .applied)
            XCTAssertEqual(window.frame, placement.frame(in: visibleFrame))
        }
    }

    func testRejectedResizeMovesTheActualUnchangedSizeAboveDock() {
        let window = LayoutAXWindow()
        window.acceptsSize = false
        let size = window.frame.size

        XCTAssertEqual(apply(.lowerLeft, to: window), .constrained)
        XCTAssertEqual(window.frame.size, size)
        XCTAssertEqual(window.frame.minY, visibleFrame.minY)
    }

    func testFixedSizeWindowIsMovedWithoutRequestingResize() {
        let window = LayoutAXWindow()

        XCTAssertEqual(apply(.lowerRight, to: window, supportsResizing: false), .constrained)
        XCTAssertEqual(window.sizeWrites, 0)
        XCTAssertEqual(window.frame.maxX, visibleFrame.maxX)
        XCTAssertEqual(window.frame.minY, visibleFrame.minY)
    }

    func testUnreadableSizeDoesNotReapplyPositionUsingAnAssumedSize() {
        var positionWrites = 0
        let adjustment = WindowLayoutAccessibilityAdjustment(
            readSize: { nil }, setSize: { _ in true },
            setPosition: { _ in positionWrites += 1; return true }
        )
        XCTAssertEqual(adjustment.apply(.lowerLeft, in: visibleFrame, supportsResizing: true), .failed)
        XCTAssertEqual(positionWrites, 1)
    }

    func testFailedFinalPositionIsReportedAsFailure() {
        let adjustment = WindowLayoutAccessibilityAdjustment(
            readSize: { CGSize(width: 1280, height: 750) },
            setSize: { _ in true }, setPosition: { _ in false }
        )
        XCTAssertEqual(adjustment.apply(.lowerLeft, in: visibleFrame, supportsResizing: true), .failed)
    }

    func testTallLowerLayoutShrinksAfterParkingAboveTheDock() {
        let screenTop: CGFloat = 1440
        let window = DockClampedWindow(
            visibleFrame: visibleFrame,
            size: CGSize(width: 1100, height: 900),
            primaryDisplayTop: screenTop
        )
        let adjustment = WindowLayoutAccessibilityAdjustment(
            readSize: { window.size },
            setSize: { window.setSize($0) },
            setPosition: { window.setPosition($0); return true }
        )

        for placement in [WindowSnapPlacement.lowerLeft, WindowSnapPlacement.lowerRight] {
            XCTAssertEqual(adjustment.apply(placement, in: visibleFrame, supportsResizing: true), .applied)
            let expected = placement.frame(in: visibleFrame)
            let upper = placement == .lowerLeft
                ? WindowSnapPlacement.upperLeft.frame(in: visibleFrame)
                : WindowSnapPlacement.upperRight.frame(in: visibleFrame)
            XCTAssertEqual(window.frame, expected)
            XCTAssertGreaterThanOrEqual(upper.minY - window.frame.maxY, WindowSnapPlacement.windowGap)
            XCTAssertGreaterThanOrEqual(window.frame.minY, visibleFrame.minY)
        }
    }

    func testHalfLayoutsGrowFromTheTargetTopLeft() {
        let screenTop: CGFloat = 1440
        let initial = CGRect(x: 400, y: 300, width: 1280, height: 665)
        for placement in [WindowSnapPlacement.halfLeft, .halfRight, .halfTop, .halfBottom] {
            let window = ScreenEdgeClampedWindow(
                visibleFrame: visibleFrame,
                frame: initial,
                primaryDisplayTop: screenTop
            )
            let adjustment = WindowLayoutAccessibilityAdjustment(
                readSize: { window.size },
                setSize: { window.setSize($0) },
                setPosition: { window.setPosition($0); return true }
            )

            XCTAssertEqual(adjustment.apply(placement, in: visibleFrame, supportsResizing: true), .applied)
            XCTAssertEqual(window.frame, placement.frame(in: visibleFrame))
        }
    }

    func testHalfLeftLiftsATooTallWindowBeforeResizing() {
        let screenTop: CGFloat = 1440
        let window = ScreenEdgeClampedWindow(
            visibleFrame: visibleFrame,
            frame: CGRect(x: 80, y: 79, width: 900, height: 1500),
            primaryDisplayTop: screenTop
        )
        let adjustment = WindowLayoutAccessibilityAdjustment(
            readSize: { window.size },
            setSize: { window.setSize($0) },
            setPosition: { window.setPosition($0); return true }
        )

        XCTAssertEqual(adjustment.apply(.halfLeft, in: visibleFrame, supportsResizing: true), .applied)
        XCTAssertEqual(window.frame, WindowSnapPlacement.halfLeft.frame(in: visibleFrame))
    }

    func testHalfLayoutsRetryWhenTheOpeningMoveDoesNotLand() {
        let screenTop: CGFloat = 1440
        let initial = CGRect(x: 1500, y: 180, width: 880, height: 420)
        for placement in [WindowSnapPlacement.halfLeft, .halfRight, .halfTop, .halfBottom] {
            for acknowledgesWithoutMoving in [false, true] {
                let window = ScreenEdgeClampedWindow(
                    visibleFrame: visibleFrame,
                    frame: initial,
                    primaryDisplayTop: screenTop
                )
                var skippedOpeningMove = false
                let adjustment = WindowLayoutAccessibilityAdjustment(
                    readSize: { window.size },
                    setSize: { window.setSize($0) },
                    setPosition: { frame in
                        if !skippedOpeningMove {
                            skippedOpeningMove = true
                            return acknowledgesWithoutMoving
                        }
                        window.setPosition(frame)
                        return true
                    }
                )

                XCTAssertEqual(
                    adjustment.apply(placement, in: visibleFrame, supportsResizing: true),
                    .applied
                )
                XCTAssertEqual(window.frame, placement.frame(in: visibleFrame))
            }
        }
    }

    func testCharacterRowKeepsTheRequestedTopInsteadOfDroppingACell() {
        let visible = CGRect(x: 0, y: 89, width: 2560, height: 1321)
        for placement in [WindowSnapPlacement.halfBottom, .lowerRight, .upperRight, .halfRight] {
            let region = placement.frame(in: visible)
            let heightMiss: CGFloat = placement.unitRect.height == 1 ? -12 : 5
            let window = RowSnappedWindow(
                frame: CGRect(x: 200, y: 200, width: 900, height: 400),
                widthHigh: region.width,
                widthQuantum: 8,
                heightHigh: region.height + heightMiss,
                heightQuantum: 30
            )
            let adjustment = WindowLayoutAccessibilityAdjustment(
                readSize: { window.frame.size },
                setSize: { window.setSize($0) },
                setPosition: { window.setPosition($0); return true }
            )

            XCTAssertEqual(adjustment.apply(placement, in: visible, supportsResizing: true), .applied)
            XCTAssertEqual(window.frame.height, region.height + heightMiss)
            XCTAssertEqual(window.frame.maxY, region.maxY)
            XCTAssertEqual(window.frame.minX, region.minX)
        }
    }

    func testHalfTopWaitsUntilTheOpeningMoveLandsBeforeGrowing() {
        let window = DeferredMoveWindow(
            frame: CGRect(x: 640, y: 400, width: 1280, height: 700),
            visibleFrame: visibleFrame
        )
        var adjustment = WindowLayoutAccessibilityAdjustment(
            readSize: { window.frame.size },
            setSize: { window.setSize($0) },
            setPosition: { window.setPosition($0); return true },
            readOrigin: { window.frame.origin }
        )
        adjustment.confirmMove = { window.landPendingMove() }

        XCTAssertEqual(adjustment.apply(.halfTop, in: visibleFrame, supportsResizing: true), .applied)
        XCTAssertEqual(window.frame, WindowSnapPlacement.halfTop.frame(in: visibleFrame))
    }

    func testHalfTopStepsOffAQuarterTileBeforeFillingTheWidth() {
        let window = TileLockedWindow(
            frame: WindowSnapPlacement.lowerLeft.frame(in: visibleFrame),
            visibleFrame: visibleFrame
        )
        let adjustment = WindowLayoutAccessibilityAdjustment(
            readSize: { window.frame.size },
            setSize: { window.setSize($0) },
            setPosition: { window.setPosition($0); return true },
            readOrigin: { window.frame.origin }
        )

        XCTAssertEqual(adjustment.apply(.halfTop, in: visibleFrame, supportsResizing: true), .applied)
        XCTAssertEqual(window.frame, WindowSnapPlacement.halfTop.frame(in: visibleFrame))
    }

    func testHalfRightStepsOffASystemTileWhenTheMoveIsIgnored() {
        let window = TileLockedWindow(
            frame: WindowSnapPlacement.halfLeft.frame(in: visibleFrame),
            visibleFrame: visibleFrame,
            ignoresPositionWhileLocked: true
        )
        var adjustment = WindowLayoutAccessibilityAdjustment(
            readSize: { window.frame.size },
            setSize: { window.setSize($0) },
            setPosition: { window.setPosition($0); return true },
            readOrigin: { window.frame.origin }
        )
        adjustment.confirmMove = {}

        XCTAssertEqual(adjustment.apply(.halfRight, in: visibleFrame, supportsResizing: true), .applied)
        XCTAssertEqual(window.frame, WindowSnapPlacement.halfRight.frame(in: visibleFrame))
    }

    private func apply(
        _ placement: WindowSnapPlacement,
        to window: LayoutAXWindow,
        in bounds: CGRect? = nil,
        supportsResizing: Bool = true
    ) -> WindowLayoutAccessibilityAdjustment.Result {
        WindowLayoutAccessibilityAdjustment(
            readSize: { window.frame.size },
            setSize: { window.setSize($0) },
            setPosition: { window.setPosition($0); return true }
        ).apply(placement, in: bounds ?? visibleFrame, supportsResizing: supportsResizing)
    }
}

/// Models an application that accepts AX writes while enforcing minimum size.
/// Resizing preserves the AX top-left position, rather than AppKit's bottom-left.
@MainActor
private final class LayoutAXWindow {
    private var axFrame = CGRect(x: 260, y: 200, width: 1400, height: 800)
    private let minimumSize: CGSize
    var acceptsSize = true
    private(set) var sizeWrites = 0

    init(minimumSize: CGSize = .zero) {
        self.minimumSize = minimumSize
    }

    var frame: CGRect {
        WindowLayoutCoordinates.flipped(axFrame, primaryDisplayTop: 1440)
    }

    func setPosition(_ frame: CGRect) {
        axFrame.origin = WindowLayoutCoordinates.flipped(frame, primaryDisplayTop: 1440).origin
    }

    func setSize(_ size: CGSize) -> Bool {
        sizeWrites += 1
        guard acceptsSize else { return false }
        axFrame.size = CGSize(
            width: max(size.width, minimumSize.width),
            height: max(size.height, minimumSize.height)
        )
        return true
    }
}

/// Ignores a resize while its bottom hangs through the Dock, matching apps that
/// acknowledge the AX write and keep the screen-clamped height.
@MainActor
private final class DockClampedWindow {
    private var axFrame: CGRect
    private let visibleFrame: CGRect
    private let primaryDisplayTop: CGFloat

    init(visibleFrame: CGRect, size: CGSize, primaryDisplayTop: CGFloat) {
        self.visibleFrame = visibleFrame
        self.primaryDisplayTop = primaryDisplayTop
        let appKit = CGRect(
            x: visibleFrame.minX + 40,
            y: visibleFrame.minY + 40,
            width: size.width,
            height: size.height
        )
        axFrame = WindowLayoutCoordinates.flipped(appKit, primaryDisplayTop: primaryDisplayTop)
    }

    var frame: CGRect {
        WindowLayoutCoordinates.flipped(axFrame, primaryDisplayTop: primaryDisplayTop)
    }

    var size: CGSize {
        frame.size
    }

    func setPosition(_ frame: CGRect) {
        axFrame.origin = WindowLayoutCoordinates.flipped(frame, primaryDisplayTop: primaryDisplayTop).origin
    }

    func setSize(_ size: CGSize) -> Bool {
        guard frame.minY >= visibleFrame.minY - 0.5 else { return true }
        axFrame.size = size
        return true
    }
}

/// Keeps the AX top-left fixed and refuses growth past the visible frame.
/// A bottom that already hangs through the Dock ignores the resize entirely.
@MainActor
private final class ScreenEdgeClampedWindow {
    private var axFrame: CGRect
    private let visibleFrame: CGRect
    private let primaryDisplayTop: CGFloat

    init(visibleFrame: CGRect, frame: CGRect, primaryDisplayTop: CGFloat) {
        self.visibleFrame = visibleFrame
        self.primaryDisplayTop = primaryDisplayTop
        axFrame = WindowLayoutCoordinates.flipped(frame, primaryDisplayTop: primaryDisplayTop)
    }

    var frame: CGRect {
        WindowLayoutCoordinates.flipped(axFrame, primaryDisplayTop: primaryDisplayTop)
    }

    var size: CGSize {
        frame.size
    }

    func setPosition(_ frame: CGRect) {
        axFrame.origin = WindowLayoutCoordinates.flipped(frame, primaryDisplayTop: primaryDisplayTop).origin
    }

    func setSize(_ size: CGSize) -> Bool {
        let current = frame
        guard current.minY >= visibleFrame.minY - 0.5 else { return true }
        let fitted = CGSize(
            width: min(size.width, max(0, visibleFrame.maxX - current.minX)),
            height: min(size.height, max(0, current.maxY - visibleFrame.minY))
        )
        let updated = CGRect(
            x: current.minX,
            y: current.maxY - fitted.height,
            width: fitted.width,
            height: fitted.height
        )
        axFrame = WindowLayoutCoordinates.flipped(updated, primaryDisplayTop: primaryDisplayTop)
        return true
    }
}

/// Rounds each edge up to its high value until the request falls a full cell below it.
@MainActor
private final class RowSnappedWindow {
    var frame: CGRect
    let widthHigh: CGFloat
    let widthQuantum: CGFloat
    let heightHigh: CGFloat
    let heightQuantum: CGFloat

    init(
        frame: CGRect,
        widthHigh: CGFloat,
        widthQuantum: CGFloat,
        heightHigh: CGFloat,
        heightQuantum: CGFloat
    ) {
        self.frame = frame
        self.widthHigh = widthHigh
        self.widthQuantum = widthQuantum
        self.heightHigh = heightHigh
        self.heightQuantum = heightQuantum
    }

    func setPosition(_ frame: CGRect) {
        // Accessibility positions the top of the passed rect and keeps the snapped height.
        self.frame.origin = CGPoint(x: frame.minX, y: frame.maxY - self.frame.height)
    }

    func setSize(_ size: CGSize) -> Bool {
        frame.size.width = snapped(size.width, high: widthHigh, quantum: widthQuantum)
        frame.size.height = snapped(size.height, high: heightHigh, quantum: heightQuantum)
        return true
    }

    private func snapped(_ requested: CGFloat, high: CGFloat, quantum: CGFloat) -> CGFloat {
        requested <= high - quantum ? high - quantum : high
    }
}

/// Applies a move only when asked to confirm it. Resizing keeps the top and
/// clamps width to the screen edge at the live origin.
@MainActor
private final class DeferredMoveWindow {
    private(set) var frame: CGRect
    private let visibleFrame: CGRect
    private var pending: CGRect?

    init(frame: CGRect, visibleFrame: CGRect) {
        self.frame = frame
        self.visibleFrame = visibleFrame
    }

    func setPosition(_ requested: CGRect) {
        pending = requested
    }

    func landPendingMove() {
        guard let pending else { return }
        frame.origin = CGPoint(x: pending.minX, y: pending.maxY - frame.height)
        self.pending = nil
    }

    func setSize(_ size: CGSize) -> Bool {
        let width = min(size.width, max(1, visibleFrame.maxX - frame.minX))
        let top = frame.maxY
        frame.size = CGSize(width: width, height: size.height)
        frame.origin.y = top - size.height
        return true
    }
}

/// Ignores a standard half or quarter while the window is still tiled.
/// A modest step off that size clears the tile.
@MainActor
private final class TileLockedWindow {
    private(set) var frame: CGRect
    private let visibleFrame: CGRect
    private let ignoresPositionWhileLocked: Bool
    private var locked = true

    init(frame: CGRect, visibleFrame: CGRect, ignoresPositionWhileLocked: Bool = false) {
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.ignoresPositionWhileLocked = ignoresPositionWhileLocked
    }

    func setPosition(_ requested: CGRect) {
        guard !locked || !ignoresPositionWhileLocked else { return }
        let size = frame.size
        frame = CGRect(
            x: requested.minX,
            y: requested.maxY - size.height,
            width: size.width,
            height: size.height
        )
    }

    func setSize(_ size: CGSize) -> Bool {
        if locked, ignores(size) {
            return true
        }
        locked = false
        let top = frame.maxY
        frame.size = size
        frame.origin.y = top - size.height
        return true
    }

    private func ignores(_ size: CGSize) -> Bool {
        let widthGap = abs(size.width - frame.width)
        let heightGap = abs(size.height - frame.height)
        if widthGap > 80 || heightGap > 80 {
            return true
        }
        if abs(size.width - visibleFrame.width) <= 2 {
            return true
        }
        return widthGap <= 16 && heightGap <= 16
    }
}
