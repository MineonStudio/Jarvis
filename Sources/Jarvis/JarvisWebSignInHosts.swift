import Foundation

/// 登录身份提供方。
///
/// AI 聚合和娱乐广场把站外地址交给系统浏览器。登录也走这条路时，授权页、
/// Cookie 和完成后的回跳都落在 Safari 里，内嵌页面收不到登录结果。
/// 身份提供方的页面留在 WKWebView 内。授权完成后的回跳经常落到另一台域名，
/// 这一跳也必须留在应用内，否则最后一步会进 Safari，登录结果回不来。
/// x.com、微博这类内容站只放行登录和 OAuth 路径，普通主页链接仍去系统浏览器。
enum JarvisWebSignInHosts {
    static func allows(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
            return false
        }
        if JarvisWebHostAllowlist.contains(host, in: identityProviderHosts) {
            return true
        }
        guard JarvisWebHostAllowlist.contains(host, in: socialLoginHosts) else {
            return false
        }
        if isLoginSubdomain(host) {
            return true
        }
        return isAuthorizationPath(url)
    }

    private static let identityProviderHosts: Set<String> = [
        "accounts.google.com",
        "myaccount.google.com",
        "accounts.youtube.com",
        "appleid.apple.com",
        "idmsa.apple.com",
        "login.microsoftonline.com",
        "login.microsoft.com",
        "login.live.com",
        "account.live.com",
        "graph.qq.com",
        "ptlogin2.qq.com",
        "open.weixin.qq.com",
        "login.weixin.qq.com",
        "api.weibo.com",
        "passport.weibo.com",
        "passport.weibo.cn",
        "sso.douyin.com",
        "open.douyin.com",
        "sso.bytedance.com",
        "signin.volcengine.com",
        "spacexsi.com",
        "grokusercontent.com",
        "grokipedia.com",
        "authenticator.cursor.sh"
    ]

    private static let socialLoginHosts: Set<String> = [
        "x.com",
        "twitter.com",
        "facebook.com",
        "weibo.com",
        "weibo.cn"
    ]

    private static let loginSubdomainLabels: Set<String> = [
        "accounts",
        "auth",
        "id",
        "login",
        "oauth",
        "passport",
        "signin",
        "sso"
    ]

    /// 整段路径组件，避免 `/auth` 误伤 `/author`。
    private static let authorizationPathComponents: Set<String> = [
        "auth",
        "authorize",
        "login",
        "login.php",
        "callback",
        "exchange-token",
        "oauth",
        "oauth2",
        "sign-in",
        "signin"
    ]

    /// 当前页是不是登录流程。平台自己的普通页面返回 false，避免聊天页把后续链接全留在应用内。
    static func shouldRemainInSignIn(_ url: URL, allowsHost: (String) -> Bool) -> Bool {
        if allows(url) {
            return true
        }
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
            return false
        }
        guard allowsHost(host) else { return false }
        return isLoginSubdomain(host) || isAuthorizationPath(url)
    }

    /// 回跳可以是任意 https，也可以是本机 http。其它 scheme 仍然取消。
    static func isCallbackTransport(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "https":
            true
        case "http":
            isLoopback(url)
        default:
            false
        }
    }

    private static func isLoopback(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1"
    }

    /// `login` / `oauth` 这类组件覆盖不了的登录路径。
    private static let authorizationComponentPairs: [(String, String)] = [
        ("account", "access"),
        ("i", "flow")
    ]

    private static func isLoginSubdomain(_ host: String) -> Bool {
        let label = host.split(separator: ".").first.map(String.init) ?? ""
        return loginSubdomainLabels.contains(label)
    }

    private static func isAuthorizationPath(_ url: URL) -> Bool {
        let components = url.path.lowercased().split(separator: "/").map(String.init)
        if components.contains(where: authorizationPathComponents.contains) {
            return true
        }
        return zip(components, components.dropFirst()).contains { lhs, rhs in
            authorizationComponentPairs.contains { pair in
                pair.0 == lhs && pair.1 == rhs
            }
        }
    }
}
