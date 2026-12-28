import AppKit
import Foundation
import WebKit

/// 导航回调还没返回时就 `load` 或打开系统浏览器，WKWebView 会丢掉之后的
/// 主页、后退、前进和刷新。先结束回调，下一轮 RunLoop 再执行后续动作。
@MainActor
enum JarvisWebNavigationHandoff {
    typealias Scheduler = @MainActor (@escaping @MainActor () -> Void) -> Void

    static func scheduleOnNextTurn(_ command: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated(command)
        }
    }

    static func openInSystemBrowser(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    static func finishPolicy(
        decision: JarvisWebPlatformNavigationDecision,
        url: URL?,
        decisionHandler: (WKNavigationActionPolicy) -> Void,
        openExternal: @escaping @MainActor (URL) -> Void = openInSystemBrowser,
        schedule: Scheduler = scheduleOnNextTurn
    ) {
        decisionHandler(decision == .allow ? .allow : .cancel)
        guard decision == .openExternally, let url else { return }
        schedule { openExternal(url) }
    }

    static func openTargetedLink(
        from webView: JarvisWebTargetedLinkTarget,
        request: URLRequest,
        loadInPlace: Bool,
        openExternal: @escaping @MainActor (URL) -> Void = openInSystemBrowser,
        schedule: Scheduler = scheduleOnNextTurn
    ) {
        schedule { [weak webView] in
            guard let webView else { return }
            if loadInPlace {
                _ = webView.load(request)
                return
            }
            guard let url = request.url else { return }
            let scheme = url.scheme
            guard scheme == "http" || scheme == "https" else { return }
            openExternal(url)
        }
    }

    /// `stopLoading` 和紧接着的 `load` 若在同一轮，取消会把新导航一起吞掉。
    static func performUserNavigation(
        on webView: JarvisWebNavigationStopping,
        schedule: Scheduler = scheduleOnNextTurn,
        _ command: @escaping @MainActor () -> Void
    ) {
        webView.stopLoading()
        schedule(command)
    }

    static func isCancellation(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled {
            return true
        }
        return nsError.domain == "WebKitErrorDomain" && nsError.code == 102
    }
}

@MainActor
protocol JarvisWebNavigationStopping: AnyObject {
    func stopLoading()
}

@MainActor
protocol JarvisWebTargetedLinkTarget: AnyObject {
    func load(_ request: URLRequest) -> WKNavigation?
}

extension WKWebView: JarvisWebNavigationStopping, JarvisWebTargetedLinkTarget {}
