import AppKit
import Foundation
import WebKit

extension JarvisWebPlatformController: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        let decision = signInTracker.decide(
            navigationAction: navigationAction,
            webView: webView,
            isPrimaryWebView: webView === self.webView,
            allowsHost: platform.allowsHost
        )
        JarvisWebNavigationHandoff.finishPolicy(
            decision: decision,
            url: navigationAction.request.url,
            decisionHandler: decisionHandler
        )
    }

    func webView(
        _: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void
    ) {
        decisionHandler(JarvisWebPlatformNavigationPolicy.allowsResponse(
            navigationResponse.response,
            canShowMIMEType: navigationResponse.canShowMIMEType
        ) ? .allow : .cancel)
    }

    func webView(_: WKWebView, didStartProvisionalNavigation _: WKNavigation?) {
        beginLoading()
        updateNavigationState()
    }

    func webView(_: WKWebView, didFinish _: WKNavigation?) {
        finishLoading()
        updateNavigationState()
    }

    func webView(
        _: WKWebView,
        didFailProvisionalNavigation _: WKNavigation?,
        withError error: Error
    ) {
        finishLoading()
        if !JarvisWebNavigationHandoff.isCancellation(error) {
            loadState = loadState.applying(.fail(error.localizedDescription))
        }
        updateNavigationState()
    }

    func webView(
        _: WKWebView,
        didFail _: WKNavigation?,
        withError error: Error
    ) {
        finishLoading()
        if !JarvisWebNavigationHandoff.isCancellation(error) {
            loadState = loadState.applying(.fail(error.localizedDescription))
        }
        updateNavigationState()
    }
}

extension JarvisWebPlatformController: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures _: WKWindowFeatures
    ) -> WKWebView? {
        guard navigationAction.targetFrame == nil else { return nil }

        // 改进 #4：弹窗数量上限，防批量 window.open 耗尽内存。
        guard popupWebViews.count < Self.maxPopupWebViews else {
            JarvisLog.notice(
                category: .security,
                event: "web.popup.limit.reached",
                result: "rejected",
                fields: ["limit": String(Self.maxPopupWebViews)]
            )
            return nil
        }

        if navigationAction.navigationType == .linkActivated {
            JarvisWebNavigationHandoff.openTargetedLink(
                from: webView,
                request: navigationAction.request,
                loadInPlace: signInTracker.allowsInAppLink(
                    navigationAction: navigationAction,
                    webView: webView,
                    allowsHost: platform.allowsHost
                )
            )
            return nil
        }

        configuration.preferences.isElementFullscreenEnabled = true
        configuration.applicationNameForUserAgent = JarvisWebPlatformUserAgent.safariCompatibleApplicationName
        let popup = WKWebView(frame: webView.bounds, configuration: configuration)
        popup.navigationDelegate = self
        popup.uiDelegate = self
        popup.autoresizingMask = [.width, .height]
        popup.underPageBackgroundColor = .controlBackgroundColor
        popup.clipsToBounds = false
        webView.addSubview(popup)
        popupWebViews.append(popup)
        popupFullscreenObservations[ObjectIdentifier(popup)] = popup.observe(
            \WKWebView.fullscreenState,
            options: [.new]
        ) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.updateMediaPlaybackSuspension()
            }
        }
        if isMediaSuspended {
            popup.setAllMediaPlaybackSuspended(true) {}
        }
        signInTracker.inherit(from: ObjectIdentifier(webView), to: ObjectIdentifier(popup))
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        signInTracker.reset(webViewID: ObjectIdentifier(webView))
        webView.removeFromSuperview()
        popupWebViews.removeAll { $0 === webView }
        popupFullscreenObservations[ObjectIdentifier(webView)]?.invalidate()
        popupFullscreenObservations[ObjectIdentifier(webView)] = nil
    }

    func webView(
        _: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame _: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        panel.begin { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
    }

    func webView(
        _: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame _: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void
    ) {
        let protocolName = origin.protocol.lowercased()
        let host = origin.host.lowercased()
        guard protocolName == "https", platform.allowsHost(host) else {
            JarvisLog.notice(
                category: .security,
                event: "web.mediaCapture.permission.denied",
                result: "untrustedOrigin",
                fields: [
                    "platform": platform.id,
                    "protocol": protocolName,
                    "host": host
                ]
            )
            decisionHandler(.deny)
            return
        }

        JarvisLog.info(
            category: .security,
            event: "web.mediaCapture.permission.requested",
            fields: [
                "platform": platform.id,
                "protocol": protocolName,
                "host": host,
                "type": String(describing: type)
            ]
        )

        Task { @MainActor [weak self] in
            guard let self else {
                decisionHandler(.deny)
                return
            }

            let granted = await requestSystemMediaAccess(for: type)
            JarvisLog.info(
                category: .security,
                event: "web.mediaCapture.permission.complete",
                result: granted ? "granted" : "denied",
                fields: [
                    "platform": platform.id,
                    "protocol": protocolName,
                    "host": host,
                    "type": String(describing: type)
                ]
            )
            decisionHandler(granted ? .grant : .deny)
        }
    }

    private func requestSystemMediaAccess(for type: WKMediaCaptureType) async -> Bool {
        guard type == .microphone else { return false }
        return await JarvisPrivacyPermissionAccess.requestMicrophoneAccess()
    }
}
