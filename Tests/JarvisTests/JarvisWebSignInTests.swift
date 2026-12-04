@testable import Jarvis
import XCTest

final class JarvisWebSignInTests: XCTestCase {
    func testGrokSignInStaysInsideSoTheCallbackCanReturn() {
        let staysInside = [
            "https://x.com/i/oauth2/authorize?client_id=abc&redirect_uri=https%3A%2F%2Fgrok.com%2F",
            "https://twitter.com/i/flow/login",
            "https://x.com/account/access",
            "https://auth.x.com/session",
            "https://accounts.google.com/o/oauth2/v2/auth?client_id=abc",
            "https://appleid.apple.com/auth/authorize",
            "https://idmsa.apple.com/appleauth/auth/authorize/signin",
            "https://accounts.x.ai/sign-in",
            "https://login.microsoftonline.com/common/oauth2/v2.0/authorize"
        ]
        assertDecision(staysInside, allowsHost: AIConversationProvider.grok.allowsHost, expected: .allow)
    }

    func testContentLinksStillOpenInTheSystemBrowser() {
        let leaves = [
            "https://x.com/grok",
            "https://x.com/author",
            "https://twitter.com/home",
            "https://www.facebook.com/tiktok",
            "https://weibo.com/u/123",
            "https://evil.example/oauth/authorize",
            "https://evil.example/login"
        ]
        assertDecision(leaves, allowsHost: AIConversationProvider.grok.allowsHost, expected: .openExternally)
        assertDecision(
            ["https://x.com/grok"],
            allowsHost: EntertainmentPlatform.youtube.allowsHost,
            expected: .openExternally
        )
    }

    func testEntertainmentSignInStaysInsideTheWebView() {
        assertDecision(
            [
                "https://accounts.google.com/o/oauth2/v2/auth",
                "https://appleid.apple.com/auth/authorize",
                "https://x.com/i/oauth2/authorize"
            ],
            allowsHost: EntertainmentPlatform.youtube.allowsHost,
            expected: .allow
        )
        assertDecision(
            [
                "https://graph.qq.com/oauth2.0/authorize",
                "https://ssl.ptlogin2.qq.com/login",
                "https://open.weixin.qq.com/connect/qrconnect",
                "https://api.weibo.com/oauth2/authorize",
                "https://passport.weibo.com/sso/signin",
                "https://weibo.com/login.php"
            ],
            allowsHost: EntertainmentPlatform.bilibili.allowsHost,
            expected: .allow
        )
        assertDecision(
            ["https://www.facebook.com/v18.0/dialog/oauth", "https://www.facebook.com/login.php"],
            allowsHost: EntertainmentPlatform.tiktok.allowsHost,
            expected: .allow
        )
        assertDecision(
            ["https://sso.douyin.com/login", "https://signin.volcengine.com/"],
            allowsHost: AIConversationProvider.doubao.allowsHost,
            expected: .allow
        )
    }

    func testOAuthCallbackStaysInsideUntilThePlatformPageReturns() {
        let grok = AIConversationProvider.grok.allowsHost
        var state = JarvisWebSignInState()

        let authorize = URL(string: "https://x.com/i/oauth2/authorize?redirect_uri=https%3A%2F%2Faccounts.x.ai%2F")
        let exchange = URL(string: "https://accounts.spacexsi.com/exchange-token/?code=abc&state=xyz")
        let relay = URL(string: "https://www.google.com/url?q=https%3A%2F%2Fgrok.com%2F")
        let home = URL(string: "https://grok.com/")
        let article = URL(string: "https://example.com/story")

        var decision: JarvisWebPlatformNavigationDecision
        (decision, state) = state.decide(
            url: authorize,
            sourceURL: URL(string: "https://grok.com/"),
            isMainFrame: true,
            shouldDownload: false,
            allowsHost: grok
        )
        XCTAssertEqual(decision, .allow)
        XCTAssertTrue(state.isSigningIn)

        (decision, state) = state.decide(
            url: exchange,
            sourceURL: authorize,
            isMainFrame: true,
            shouldDownload: false,
            allowsHost: grok
        )
        XCTAssertEqual(decision, .allow)
        XCTAssertTrue(state.isSigningIn)

        (decision, state) = state.decide(
            url: relay,
            sourceURL: exchange,
            isMainFrame: true,
            shouldDownload: false,
            allowsHost: grok
        )
        XCTAssertEqual(decision, .allow)
        XCTAssertTrue(state.isSigningIn)

        (decision, state) = state.decide(
            url: home,
            sourceURL: relay,
            isMainFrame: true,
            shouldDownload: false,
            allowsHost: grok
        )
        XCTAssertEqual(decision, .allow)
        XCTAssertFalse(state.isSigningIn)

        (decision, _) = state.decide(
            url: article,
            sourceURL: home,
            isMainFrame: true,
            shouldDownload: false,
            allowsHost: grok
        )
        XCTAssertEqual(decision, .openExternally)
    }

    func testCallbackFromTheSignInPageStaysInsideBeforeTheSessionIsRecorded() {
        let state = JarvisWebSignInState()
        let (decision, next) = state.decide(
            url: URL(string: "https://accounts.spacexsi.com/exchange-token/?code=abc"),
            sourceURL: URL(string: "https://accounts.google.com/o/oauth2/v2/auth"),
            isMainFrame: true,
            shouldDownload: false,
            allowsHost: AIConversationProvider.grok.allowsHost
        )
        XCTAssertEqual(decision, .allow)
        XCTAssertTrue(next.isSigningIn)
    }

    func testSignInNavigationStillCancelsDownloadsAndBlocksCustomSchemes() {
        XCTAssertEqual(
            JarvisWebPlatformNavigationPolicy.decision(
                url: URL(string: "https://accounts.google.com/o/oauth2/v2/auth"),
                isMainFrame: true,
                shouldDownload: true,
                allowsHost: AIConversationProvider.grok.allowsHost
            ),
            .cancel
        )
        XCTAssertEqual(
            JarvisWebPlatformNavigationPolicy.decision(
                url: URL(string: "com.grok.oauth://callback"),
                isMainFrame: true,
                shouldDownload: false,
                allowsHost: AIConversationProvider.grok.allowsHost
            ),
            .cancel
        )
        let signingIn = JarvisWebSignInState(isSigningIn: true)
        let (download, _) = signingIn.decide(
            url: URL(string: "https://accounts.spacexsi.com/exchange-token/?code=abc"),
            sourceURL: URL(string: "https://x.com/i/oauth2/authorize"),
            isMainFrame: true,
            shouldDownload: true,
            allowsHost: AIConversationProvider.grok.allowsHost
        )
        XCTAssertEqual(download, .cancel)
        let (customScheme, _) = signingIn.decide(
            url: URL(string: "com.grok.oauth://callback"),
            sourceURL: URL(string: "https://x.com/i/oauth2/authorize"),
            isMainFrame: true,
            shouldDownload: false,
            allowsHost: AIConversationProvider.grok.allowsHost
        )
        XCTAssertEqual(customScheme, .cancel)
        let (loopback, stillSigningIn) = signingIn.decide(
            url: URL(string: "http://127.0.0.1:56121/callback?code=abc"),
            sourceURL: URL(string: "https://auth.x.ai/oauth2/authorize"),
            isMainFrame: true,
            shouldDownload: false,
            allowsHost: AIConversationProvider.grok.allowsHost
        )
        XCTAssertEqual(loopback, .allow)
        XCTAssertTrue(stillSigningIn.isSigningIn)
    }

    private func assertDecision(
        _ rawURLs: [String],
        allowsHost: @escaping (String) -> Bool,
        expected: JarvisWebPlatformNavigationDecision,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for rawURL in rawURLs {
            XCTAssertEqual(
                JarvisWebPlatformNavigationPolicy.decision(
                    url: URL(string: rawURL),
                    isMainFrame: true,
                    shouldDownload: false,
                    allowsHost: allowsHost
                ),
                expected,
                rawURL,
                file: file,
                line: line
            )
        }
    }
}
