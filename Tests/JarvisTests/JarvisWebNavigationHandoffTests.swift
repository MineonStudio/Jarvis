@testable import Jarvis
import WebKit
import XCTest

@MainActor
final class JarvisWebNavigationHandoffTests: XCTestCase {
    func testExternalLinkCancelsBeforeTheSystemBrowserOpens() throws {
        let scheduler = RecordingScheduler()
        var policy: WKNavigationActionPolicy?
        var opened: [URL] = []
        let url = try XCTUnwrap(URL(string: "https://example.com/story"))

        JarvisWebNavigationHandoff.finishPolicy(
            decision: .openExternally,
            url: url,
            decisionHandler: { policy = $0 },
            openExternal: { opened.append($0) },
            schedule: scheduler.schedule
        )

        XCTAssertEqual(policy, .cancel)
        XCTAssertTrue(opened.isEmpty)
        scheduler.run()
        XCTAssertEqual(opened, [url])
    }

    func testAllowedAndCancelledNavigationsDoNotOpenTheSystemBrowser() {
        let scheduler = RecordingScheduler()
        var policies: [WKNavigationActionPolicy] = []
        let url = URL(string: "https://example.com/story")

        for decision in [JarvisWebPlatformNavigationDecision.allow, .cancel] {
            JarvisWebNavigationHandoff.finishPolicy(
                decision: decision,
                url: url,
                decisionHandler: { policies.append($0) },
                openExternal: { url in XCTFail("opened \(url)") },
                schedule: scheduler.schedule
            )
        }

        XCTAssertEqual(policies, [.allow, .cancel])
        XCTAssertTrue(scheduler.commands.isEmpty)
    }

    func testTargetedLinkLoadsOrOpensOnlyAfterThePopupCallbackReturns() throws {
        let scheduler = RecordingScheduler()
        let webView = RecordingLinkTarget()
        var opened: [URL] = []
        let page = try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=abc"))
        let external = try XCTUnwrap(URL(string: "https://example.com/out"))
        let insecure = try XCTUnwrap(URL(string: "http://example.com/out"))
        let file = try XCTUnwrap(URL(string: "file:///tmp/video.mp4"))

        JarvisWebNavigationHandoff.openTargetedLink(
            from: webView,
            request: URLRequest(url: page),
            loadInPlace: true,
            openExternal: { opened.append($0) },
            schedule: scheduler.schedule
        )
        JarvisWebNavigationHandoff.openTargetedLink(
            from: webView,
            request: URLRequest(url: external),
            loadInPlace: false,
            openExternal: { opened.append($0) },
            schedule: scheduler.schedule
        )
        JarvisWebNavigationHandoff.openTargetedLink(
            from: webView,
            request: URLRequest(url: insecure),
            loadInPlace: false,
            openExternal: { opened.append($0) },
            schedule: scheduler.schedule
        )
        JarvisWebNavigationHandoff.openTargetedLink(
            from: webView,
            request: URLRequest(url: file),
            loadInPlace: false,
            openExternal: { opened.append($0) },
            schedule: scheduler.schedule
        )
        var blank = URLRequest(url: page)
        blank.url = nil
        JarvisWebNavigationHandoff.openTargetedLink(
            from: webView,
            request: blank,
            loadInPlace: false,
            openExternal: { opened.append($0) },
            schedule: scheduler.schedule
        )

        XCTAssertTrue(webView.requests.isEmpty)
        XCTAssertTrue(opened.isEmpty)
        scheduler.run()
        XCTAssertEqual(webView.requests.map(\.url), [page])
        XCTAssertEqual(opened, [external, insecure])
    }

    func testUserNavigationStopsTheCurrentLoadBeforeRunningTheCommand() {
        let scheduler = RecordingScheduler()
        let webView = RecordingNavigationWebView()
        var ran = false

        JarvisWebNavigationHandoff.performUserNavigation(on: webView, schedule: scheduler.schedule) {
            ran = true
            XCTAssertEqual(webView.events, ["stop"])
        }

        XCTAssertFalse(ran)
        XCTAssertEqual(webView.events, ["stop"])
        scheduler.run()
        XCTAssertTrue(ran)
    }

    func testDefaultSchedulerWaitsForTheNextTurn() async {
        let ran = expectation(description: "next turn")
        var started = false
        JarvisWebNavigationHandoff.scheduleOnNextTurn {
            started = true
            ran.fulfill()
        }
        XCTAssertFalse(started)
        await fulfillment(of: [ran], timeout: 1)
        XCTAssertTrue(started)
    }

    func testCancellationCoversWebKitFrameInterruption() {
        XCTAssertTrue(
            JarvisWebNavigationHandoff.isCancellation(
                NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)
            )
        )
        XCTAssertTrue(
            JarvisWebNavigationHandoff.isCancellation(
                NSError(domain: "WebKitErrorDomain", code: 102)
            )
        )
        XCTAssertFalse(
            JarvisWebNavigationHandoff.isCancellation(
                NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
            )
        )
    }
}

@MainActor
private final class RecordingScheduler {
    var commands: [@MainActor () -> Void] = []

    func schedule(_ command: @escaping @MainActor () -> Void) {
        commands.append(command)
    }

    func run() {
        let pending = commands
        commands.removeAll()
        pending.forEach { $0() }
    }
}

@MainActor
private final class RecordingLinkTarget: JarvisWebTargetedLinkTarget {
    var requests: [URLRequest] = []

    func load(_ request: URLRequest) -> WKNavigation? {
        requests.append(request)
        return nil
    }
}

@MainActor
private final class RecordingNavigationWebView: JarvisWebNavigationStopping {
    var events: [String] = []

    func stopLoading() {
        events.append("stop")
    }
}
