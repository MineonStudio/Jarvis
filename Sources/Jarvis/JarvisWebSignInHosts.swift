import Foundation

/// 登录身份提供方。
///
/// AI 聚合和娱乐广场把站外地址交给系统浏览器。登录也走这条路时，授权页、
/// Cookie 和完成后的回跳都落在 Safari 里，内嵌页面收不到登录结果。
/// 身份提供方的页面留在 WKWebView 内，完成后再回到各平台自己的白名单。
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
        "signin.volcengine.com"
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
        "oauth",
        "oauth2",
        "sign-in",
        "signin"
    ]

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
