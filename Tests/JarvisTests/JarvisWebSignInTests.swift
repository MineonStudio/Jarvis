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
