import WebKit

/// 一次登录从身份提供方开始，到回到平台页面结束。
/// 中间的回跳域名不固定（例如授权页之后的 exchange-token），不能逐个提前写死。
struct JarvisWebSignInState: Equatable {
    var isSigningIn = false

    func decide(
        url: URL?,
        sourceURL: URL?,
        isMainFrame: Bool,
        shouldDownload: Bool,
        allowsHost: (String) -> Bool
    ) -> (JarvisWebPlatformNavigationDecision, JarvisWebSignInState) {
        var decision = JarvisWebPlatformNavigationPolicy.decision(
            url: url,
            isMainFrame: isMainFrame,
            shouldDownload: shouldDownload,
            allowsHost: allowsHost
        )
        let sourceContinues = sourceURL.map {
            JarvisWebSignInHosts.shouldRemainInSignIn($0, allowsHost: allowsHost)
        } ?? false
        if decision == .openExternally,
           isSigningIn || sourceContinues,
           let url,
           JarvisWebSignInHosts.isCallbackTransport(url)
        {
            decision = .allow
        }
        let next = nextState(
            decision: decision,
            url: url,
            sourceContinues: sourceContinues,
            isMainFrame: isMainFrame,
            allowsHost: allowsHost
        )
        return (decision, next)
    }

    private func nextState(
        decision: JarvisWebPlatformNavigationDecision,
        url: URL?,
        sourceContinues: Bool,
        isMainFrame: Bool,
        allowsHost: (String) -> Bool
    ) -> JarvisWebSignInState {
        guard decision == .allow, isMainFrame else { return self }
        var next = self
        if let url, JarvisWebSignInHosts.shouldRemainInSignIn(url, allowsHost: allowsHost) {
            next.isSigningIn = true
        } else if let host = url?.host, allowsHost(host) {
            next.isSigningIn = false
        } else if isSigningIn || sourceContinues {
            next.isSigningIn = true
        }
        return next
    }
}

@MainActor
final class JarvisWebSignInTracker {
    private var states: [ObjectIdentifier: JarvisWebSignInState] = [:]

    func decide(
        navigationAction: WKNavigationAction,
        webView: WKWebView,
        isPrimaryWebView: Bool,
        allowsHost: (String) -> Bool
    ) -> JarvisWebPlatformNavigationDecision {
        let webViewID = ObjectIdentifier(webView)
        let current = states[webViewID] ?? JarvisWebSignInState()
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? isPrimaryWebView
        let (decision, next) = current.decide(
            url: navigationAction.request.url,
            sourceURL: Self.sourceURL(from: navigationAction.sourceFrame),
            isMainFrame: isMainFrame,
            shouldDownload: navigationAction.shouldPerformDownload,
            allowsHost: allowsHost
        )
        states[webViewID] = next
        return decision
    }

    func allowsInAppLink(
        navigationAction: WKNavigationAction,
        webView: WKWebView,
        allowsHost: (String) -> Bool
    ) -> Bool {
        let current = states[ObjectIdentifier(webView)] ?? JarvisWebSignInState()
        let (decision, _) = current.decide(
            url: navigationAction.request.url,
            sourceURL: Self.sourceURL(from: navigationAction.sourceFrame),
            isMainFrame: true,
            shouldDownload: false,
            allowsHost: allowsHost
        )
        return decision == .allow
    }

    func inherit(from source: ObjectIdentifier, to destination: ObjectIdentifier) {
        guard source != destination else { return }
        states[destination] = states[source] ?? JarvisWebSignInState()
    }

    func reset(webViewID: ObjectIdentifier) {
        states[webViewID] = nil
    }

    private static func sourceURL(from frame: WKFrameInfo) -> URL? {
        if let url = frame.request.url, url.scheme?.lowercased() != "about" {
            return url
        }
        let origin = frame.securityOrigin
        guard !origin.host.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = origin.protocol
        components.host = origin.host
        return components.url
    }
}
