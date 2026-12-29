import AppKit
@testable import Jarvis
import XCTest

@MainActor
final class WindowLayoutEngineTests: XCTestCase {
    private let visibleFrame = CGRect(x: 0, y: 79, width: 2560, height: 1331)

    func testSuccessfulAXResizeClampedToMinimumHeightKeepsLowerLayoutsAboveDock() async {
        for placement: WindowSnapPlacement in [.lowerLeft, .lowerRight, .halfBottom] {
            let window = LayoutAXWindow(minimumSize: CGSize(width: 800, height: 750))

            let result = await apply(placement, to: window)

            XCTAssertEqual(result, .constrained)
            XCTAssertEqual(window.frame.height, 750)
            XCTAssertEqual(window.frame.minY, visibleFrame.minY, accuracy: 0.001)
            XCTAssertTrue(visibleFrame.contains(window.frame))
        }
    }

    func testSizeLimitsKeepAllLayoutsInsideAnOffsetDisplayWithSideDock() async {
        let visible = CGRect(x: -1840, y: 1100, width: 1840, height: 1000)
        for placement in WindowSnapPlacement.allCases {
            let window = LayoutAXWindow(minimumSize: CGSize(width: 1100, height: 750))

            let result = await apply(placement, to: window, in: visible)
            XCTAssertEqual(result, .constrained)
            XCTAssertTrue(visible.contains(window.frame))
            if placement.unitRect.minX > 0 {
                XCTAssertEqual(window.frame.maxX, visible.maxX)
            }
        }
    }

    func testUnconstrainedResizeStillUsesExactRequestedFrame() async {
        for placement in WindowSnapPlacement.allCases {
            let window = LayoutAXWindow()

            let result = await apply(placement, to: window)
            XCTAssertEqual(result, .applied)
            XCTAssertEqual(window.frame, placement.frame(in: visibleFrame))
        }
    }

    func testRejectedResizeMovesTheActualUnchangedSizeAboveDock() async {
        let window = LayoutAXWindow()
        window.acceptsSize = false
        let size = window.frame.size

        let result = await apply(.lowerLeft, to: window)
        XCTAssertEqual(result, .constrained)
        XCTAssertEqual(window.frame.size, size)
        XCTAssertEqual(window.frame.minY, visibleFrame.minY)
    }

    func testFixedSizeWindowIsMovedWithoutRequestingResize() async {
        let window = LayoutAXWindow()

        let result = await apply(.lowerRight, to: window, supportsResizing: false)
        XCTAssertEqual(result, .constrained)
        XCTAssertEqual(window.sizeWrites, 0)
        XCTAssertEqual(window.frame.maxX, visibleFrame.maxX)
        XCTAssertEqual(window.frame.minY, visibleFrame.minY)
    }

    func testUnreadableFramePreventsAllWrites() async {
        let engine = WindowLayoutEngine(
            readFrame: { nil },
            driver: .native { _ in XCTFail("Cannot safely adjust a missing window") }
        )
        let result = await engine.apply(.lowerLeft, in: visibleFrame)
        XCTAssertEqual(result, .failed)
    }

    func testFinalPositionMustBeObservedEvenWhenAcknowledged() async {
        for acknowledged in [false, true] {
            let engine = WindowLayoutEngine(
                readFrame: { CGRect(x: 500, y: 500, width: 1280, height: 750) },
                driver: .accessibility(move: { _ in acknowledged }, resize: { _ in true }),
                pause: { _ in }
            )
            let result = await engine.apply(.lowerLeft, in: visibleFrame)
            XCTAssertEqual(result, .failed)
        }
    }

    func testTallLowerLayoutShrinksAfterParkingAboveTheDock() async {
        let screenTop: CGFloat = 1440
        let window = DockClampedWindow(
            visibleFrame: visibleFrame,
            size: CGSize(width: 1100, height: 900),
            primaryDisplayTop: screenTop
        )
        for placement in [WindowSnapPlacement.lowerLeft, WindowSnapPlacement.lowerRight] {
            let result = await apply(placement, to: window)
            XCTAssertEqual(result, .applied)
            let expected = placement.frame(in: visibleFrame)
            let upper = placement == .lowerLeft
                ? WindowSnapPlacement.upperLeft.frame(in: visibleFrame)
                : WindowSnapPlacement.upperRight.frame(in: visibleFrame)
            XCTAssertEqual(window.frame, expected)
            XCTAssertGreaterThanOrEqual(upper.minY - window.frame.maxY, WindowSnapPlacement.windowGap)
            XCTAssertGreaterThanOrEqual(window.frame.minY, visibleFrame.minY)
        }
    }

    func testHalfLayoutsGrowFromTheTargetTopLeft() async {
        let screenTop: CGFloat = 1440
        let initial = CGRect(x: 400, y: 300, width: 1280, height: 665)
        for placement in [WindowSnapPlacement.halfLeft, .halfRight, .halfTop, .halfBottom] {
            let window = ScreenEdgeClampedWindow(
                visibleFrame: visibleFrame,
                frame: initial,
                primaryDisplayTop: screenTop
            )
            let result = await apply(placement, to: window)
            XCTAssertEqual(result, .applied)
            XCTAssertEqual(window.frame, placement.frame(in: visibleFrame))
        }
    }

    func testHalfLeftLiftsATooTallWindowBeforeResizing() async {
        let screenTop: CGFloat = 1440
        let window = ScreenEdgeClampedWindow(
            visibleFrame: visibleFrame,
            frame: CGRect(x: 80, y: 79, width: 900, height: 1500),
            primaryDisplayTop: screenTop
        )
        let result = await apply(.halfLeft, to: window)
        XCTAssertEqual(result, .applied)
        XCTAssertEqual(window.frame, WindowSnapPlacement.halfLeft.frame(in: visibleFrame))
    }

    func testHalfLayoutsRetryWhenTheOpeningMoveDoesNotLand() async {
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
                let result = await apply(placement, to: window, move: { frame in
                    if !skippedOpeningMove {
                        skippedOpeningMove = true
                        return acknowledgesWithoutMoving
                    }
                    window.setPosition(frame)
                    return true
                })
                XCTAssertEqual(result, .applied)
                XCTAssertEqual(window.frame, placement.frame(in: visibleFrame))
            }
        }
    }

    func testCharacterRowKeepsTheRequestedTopInsteadOfDroppingACell() async {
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
            let result = await apply(placement, to: window, in: visible)
            XCTAssertEqual(result, .constrained)
            XCTAssertEqual(window.frame.height, region.height + heightMiss)
            XCTAssertEqual(window.frame.maxY, region.maxY)
            XCTAssertEqual(window.frame.minX, region.minX)
        }
    }

    func testHalfTopWaitsUntilTheOpeningMoveLandsBeforeGrowing() async {
        let window = DeferredMoveWindow(
            frame: CGRect(x: 640, y: 400, width: 1280, height: 700),
            visibleFrame: visibleFrame
        )
        let result = await apply(.halfTop, to: window, pause: { window.landPendingMove() })
        XCTAssertEqual(result, .applied)
        XCTAssertEqual(window.frame, WindowSnapPlacement.halfTop.frame(in: visibleFrame))
    }

    func testHalfTopStepsOffAQuarterTileBeforeFillingTheWidth() async {
        let window = TileLockedWindow(
            frame: WindowSnapPlacement.lowerLeft.frame(in: visibleFrame),
            visibleFrame: visibleFrame
        )
        let result = await apply(.halfTop, to: window)
        XCTAssertEqual(result, .applied)
        XCTAssertEqual(window.frame, WindowSnapPlacement.halfTop.frame(in: visibleFrame))
    }

    func testHalfRightStepsOffASystemTileWhenTheMoveIsIgnored() async {
        let window = TileLockedWindow(
            frame: WindowSnapPlacement.halfLeft.frame(in: visibleFrame),
            visibleFrame: visibleFrame,
            ignoresPositionWhileLocked: true
        )
        let result = await apply(.halfRight, to: window)
        XCTAssertEqual(result, .applied)
        XCTAssertEqual(window.frame, WindowSnapPlacement.halfRight.frame(in: visibleFrame))
    }

    func testThreeIgnoredResizesNeverReplaceTheGoalWithASmallerFrame() async {
        let bounds = CGRect(x: 0, y: 76, width: 2560, height: 1334)
        var frame = CGRect(x: 23, y: 300, width: 1000, height: 800)
        var requests: [CGSize] = []
        let engine = WindowLayoutEngine(
            readFrame: { frame },
            driver: .accessibility(move: { rect in
                frame.origin = CGPoint(x: rect.minX, y: rect.maxY - frame.height)
                return true
            }, resize: { size in
                requests.append(size)
                if requests.count > 3 {
                    let top = frame.maxY
                    frame.size = size
                    frame.origin.y = top - size.height
                }
                return true
            }),
            pause: { _ in }
        )
        let result = await engine.apply(.halfTop, in: bounds)
        let goal = CGRect(x: 0, y: 743, width: 2560, height: 667)
        XCTAssertEqual(result, .applied)
        XCTAssertEqual(frame, goal)
        XCTAssertEqual(requests, Array(repeating: goal.size, count: 4))
    }

    func testTenPointsShortIsNotSuccess() async {
        let goal = WindowSnapPlacement.halfTop.frame(in: visibleFrame)
        var frame = goal
        frame.size.width -= 10
        let engine = WindowLayoutEngine(
            readFrame: { frame },
            driver: .accessibility(move: { _ in true }, resize: { _ in true }),
            pause: { _ in }
        )
        let result = await engine.apply(.halfTop, in: visibleFrame)
        XCTAssertEqual(result, .constrained)
        XCTAssertEqual(frame.width, goal.width - 10)
    }

    func testLateRestoreIsCorrectedUnlessUserTakesOver() async {
        let manual = CGRect(x: 300, y: 250, width: 973, height: 741)
        let goal = WindowSnapPlacement.lowerRight.frame(in: visibleFrame)
        for userTakesOver in [true, false] {
            var frame = manual
            var current = true
            var writes = 0
            var observations = 0
            let engine = WindowLayoutEngine(
                readFrame: { frame },
                driver: .native { frame = $0; writes += 1 },
                isCurrent: { current },
                pause: { _ in
                    observations += 1
                    if observations == 2 {
                        XCTAssertEqual(frame, goal)
                        frame = manual
                        current = !userTakesOver
                    }
                }
            )
            let result = await engine.apply(.lowerRight, in: visibleFrame)
            XCTAssertEqual(result, userTakesOver ? .cancelled : .applied)
            XCTAssertEqual(frame, userTakesOver ? manual : goal)
            XCTAssertEqual(writes, userTakesOver ? 1 : 2)
        }
    }

    private func apply(
        _ placement: WindowSnapPlacement,
        to window: LayoutTestWindow,
        in bounds: CGRect? = nil,
        supportsResizing: Bool = true,
        move: ((CGRect) -> Bool)? = nil,
        pause: @escaping () -> Void = {}
    ) async -> WindowLayoutEngine.Result {
        let resize: (CGSize) -> Bool = { window.setSize($0) }
        let position: (CGRect) -> Bool = move ?? { window.setPosition($0); return true }
        let engine = WindowLayoutEngine(
            readFrame: { window.frame },
            driver: .accessibility(
                move: position,
                resize: supportsResizing ? resize : nil
            ),
            pause: { _ in pause() }
        )
        return await engine.apply(placement, in: bounds ?? visibleFrame)
    }
}

extension WindowLayoutEngineTests {
    func testAnimatedWindowDoesNotReceiveAnotherWriteUntilItsVisibleFrameCatchesUp() async {
        let bounds = CGRect(x: 0, y: 77, width: 2560, height: 1333)
        let cases: [(WindowSnapPlacement, CGRect)] = [
            (.halfLeft, CGRect(x: 656, y: 205, width: 1586, height: 901)),
            (.halfRight, CGRect(x: 245, y: 129, width: 2195, height: 1062))
        ]
        for (placement, initial) in cases {
            var reported = initial
            var visible = initial
            var remaining = 0
            let engine = WindowLayoutEngine(
                readFrame: { reported },
                driver: .accessibility(move: { next in
                    XCTAssertEqual(visible, reported, "Move interrupted an animation")
                    reported.origin = CGPoint(x: next.minX, y: next.maxY - reported.height)
                    remaining = 10
                    return true
                }, resize: { size in
                    XCTAssertEqual(visible, reported, "Resize interrupted an animation")
                    reported = CGRect(x: visible.minX, y: visible.maxY - size.height, width: size.width, height: size.height)
                    remaining = 10
                    return true
                }),
                presentedFrame: { visible },
                pause: { _ in
                    if remaining > 0 {
                        remaining -= 1
                        if remaining == 0 {
                            visible = reported
                        }
                    }
                }
            )
            let result = await engine.apply(placement, in: bounds)
            XCTAssertEqual(result, .applied)
            XCTAssertEqual(visible, placement.frame(in: bounds))
        }
    }

    func testStalledAnimationCannotClaimSuccessOrOverwriteUserDrag() async {
        for takeOver in [false, true] {
            let initial = CGRect(x: 400, y: 100, width: 1500, height: 800)
            var reported = initial
            var polls = 0
            let engine = WindowLayoutEngine(
                readFrame: { reported },
                driver: .accessibility(move: { reported = $0; return true }, resize: { _ in
                    XCTFail("The previous move is still in progress")
                    return false
                }),
                presentedFrame: { initial },
                isCurrent: { !takeOver || polls < 3 },
                pause: { _ in polls += 1 }
            )
            let result = await engine.apply(.halfLeft, in: visibleFrame)
            XCTAssertEqual(result, takeOver ? .cancelled : .failed)
            XCTAssertLessThan(polls, 30)
        }
    }
}

@MainActor
private protocol LayoutTestWindow: AnyObject {
    var frame: CGRect { get }
    func setPosition(_ frame: CGRect)
    func setSize(_ size: CGSize) -> Bool
}

/// Models an application that accepts AX writes while enforcing minimum size.
/// Resizing preserves the AX top-left position, rather than AppKit's bottom-left.
@MainActor
private final class LayoutAXWindow: LayoutTestWindow {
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
private final class DockClampedWindow: LayoutTestWindow {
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
private final class ScreenEdgeClampedWindow: LayoutTestWindow {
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
private final class RowSnappedWindow: LayoutTestWindow {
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
private final class DeferredMoveWindow: LayoutTestWindow {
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
private final class TileLockedWindow: LayoutTestWindow {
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
