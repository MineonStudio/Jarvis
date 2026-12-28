import AppKit
@testable import Jarvis
import XCTest

@MainActor
final class HomeIdleTests: XCTestCase {
    func testMovementResumesAnimationButRepeatedCoordinatesDoNot() async {
        let tracker = JarvisHomePointerTracker()
        tracker.location = CGPoint(x: 12, y: 25)
        XCTAssertFalse(tracker.isIdle)

        tracker.noteActivity(at: .now.advanced(by: .seconds(-9)))
        await tracker.waitForIdle()
        XCTAssertTrue(tracker.isIdle)

        tracker.location = CGPoint(x: 12, y: 25)
        XCTAssertTrue(tracker.isIdle)
        tracker.location = CGPoint(x: 13, y: 25)
        XCTAssertFalse(tracker.isIdle)
    }

    func testCancelledWaitCannotPutReactivatedHomeToSleep() async {
        let tracker = JarvisHomePointerTracker()
        tracker.noteActivity(at: .now.advanced(by: .seconds(-9)))
        let oldWait = Task { await tracker.waitForIdle() }
        oldWait.cancel()
        tracker.noteActivity()
        await oldWait.value
        XCTAssertFalse(tracker.isIdle)
    }

    func testVideoFramesUseTheSharedPurgeableThumbnailCache() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let frame = try XCTUnwrap(CGContext(
            data: nil, width: 32, height: 18, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage())
        let image = JarvisThumbnailCache.store(frame, fileURL: url, maxPixelSize: 32, token: "video")
        XCTAssertIdentical(JarvisThumbnailCache.cached(fileURL: url, maxPixelSize: 32, token: "video"), image)
        XCTAssertNil(JarvisThumbnailCache.cached(fileURL: url, maxPixelSize: 32))
        XCTAssertNil(JarvisThumbnailCache.cached(fileURL: url, maxPixelSize: 64, token: "video"))
        JarvisThumbnailCache.purge()
        XCTAssertNil(JarvisThumbnailCache.cached(fileURL: url, maxPixelSize: 32, token: "video"))
    }
}
