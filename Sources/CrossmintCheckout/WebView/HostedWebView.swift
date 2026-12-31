//
//  HostedWebView.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 8/17/26.
//

import SwiftUI
import WebKit

struct HostedWebView: UIViewRepresentable {
    let url: String
    let navigationPolicy: NavigationPolicy
    var clientSecret: String?
    var allowsMediaCapture = false
    var isScrollEnabled = false
    var injectsViewportScript = true
    var reloadsAfterProcessTermination = false
    var logAttributes: [String: String] = [:]
    var onMessage: @MainActor (Any, BridgeResponder) -> Void = { _, _ in }
    var onLoadFailure: ((String, _ statusCode: Int?) -> Void)?
    var onUpdate: (@MainActor () -> Void)?
    var onPageOpened: (@MainActor (BridgeResponder) -> Void)?
    var onPageClosed: (@MainActor (BridgeResponder) -> Void)?

    private static let messageHandlerName = "crossmint"

    private static let bridgeShimScript = """
    window.ReactNativeWebView = { postMessage: function(message) {
        window.webkit.messageHandlers.\(messageHandlerName).postMessage(message);
    } };
    """

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: makeConfiguration(coordinator: context.coordinator))
        webView.scrollView.isScrollEnabled = isScrollEnabled
        webView.scrollView.bounces = false
        webView.scrollView.alwaysBounceVertical = false
        webView.scrollView.alwaysBounceHorizontal = false
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        #if DEBUG
        if #available(iOS 16.4, *) {
            webView.isInspectable = true
        }
        #endif

        onUpdate?()
        context.coordinator.responder.webView = webView
        if let onPageOpened {
            let responder = context.coordinator.responder
            Task { onPageOpened(responder) }
        }
        context.coordinator.load(url, in: webView)

        return webView
    }

    private func makeConfiguration(coordinator: Coordinator) -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.defaultWebpagePreferences.preferredContentMode = .mobile
        config.applicationNameForUserAgent = "CrossmintCheckout"

        config.userContentController.addUserScript(
            WKUserScript(source: Self.bridgeShimScript, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        )
        config.userContentController.add(coordinator, name: Self.messageHandlerName)

        if injectsViewportScript {
            let viewportScript = """
            var meta = document.createElement('meta');
            meta.name = 'viewport';
            meta.content = 'width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no';
            document.getElementsByTagName('head')[0].appendChild(meta);
            """
            config.userContentController.addUserScript(
                WKUserScript(source: viewportScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
            )
        }

        return config
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.update(to: self, in: uiView)
        onUpdate?()
    }

    func mediaCaptureDecision(for type: WKMediaCaptureType, originProtocol: String, originHost: String) -> WKPermissionDecision {
        guard allowsMediaCapture, type == .camera,
              navigationPolicy.allowsCamera(originProtocol: originProtocol, originHost: originHost)
        else { return .prompt }
        return .grant
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(host: self)
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(
            forName: messageHandlerName
        )
        coordinator.responder.webView = nil
        if let onPageClosed = coordinator.host.onPageClosed {
            let responder = coordinator.responder
            Task { onPageClosed(responder) }
        }
        coordinator.secretRequest = .pending
        Logger.checkout.debug(LogEvents.webviewDismantled, attributes: coordinator.host.logAttributes)
    }

    enum SecretRequest {
        case pending
        case watched(Task<Void, Never>)
        case received
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        var host: HostedWebView
        let responder = BridgeResponder()
        private var loadedURL: String?
        private var loadedClientSecret: String?
        fileprivate(set) var secretRequest = SecretRequest.pending {
            didSet {
                if case .watched(let watch) = oldValue { watch.cancel() }
            }
        }
        var waitForSecretRequest: @MainActor () async throws -> Void = {
            try await Task.sleep(nanoseconds: 10_000_000_000)
        }
        private var loadFailureGate = LoadFailureGate()
        private var loadStartedAt: Date?
        private var reloadedAfterTermination = false

        init(host: HostedWebView) {
            self.host = host
        }

        func update(to host: HostedWebView, in webView: WKWebView) {
            self.host = host
            if loadedURL != host.url || loadedClientSecret != host.clientSecret {
                load(host.url, in: webView)
            }
        }

        func load(_ url: String, in webView: WKWebView) {
            loadedURL = url
            loadedClientSecret = host.clientSecret
            secretRequest = .pending
            loadFailureGate = LoadFailureGate()
            guard let url = URL(string: url) else {
                Logger.checkout.error(LogEvents.webviewUrlInvalid, attributes: host.logAttributes)
                return
            }
            loadStartedAt = Date()
            Logger.checkout.info(LogEvents.webviewLoadStart, attributes: attributes(for: url))
            webView.load(URLRequest(url: url))
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            receive(message.body, frameURL: message.frameInfo.request.url, isMainFrame: message.frameInfo.isMainFrame)
        }

        func receive(_ body: Any, frameURL: URL?, isMainFrame: Bool) {
            guard isMainFrame else {
                Logger.checkout.debug(LogEvents.bridgeInboundIgnored, attributes: attributes(["reason": "subframe"]))
                return
            }
            guard host.navigationPolicy.trustsMessages(from: frameURL) else {
                Logger.checkout.warning(LogEvents.bridgeInboundIgnored, attributes: attributes(["reason": "foreign-page"]))
                return
            }
            guard let (event, _) = BridgeDecoding.eventName(of: body) else {
                Logger.checkout.warning(LogEvents.bridgeInboundIgnored, attributes: attributes(["reason": "not-an-event"]))
                return
            }
            Logger.checkout.debug(LogEvents.bridgeInbound, attributes: attributes(["event": event]))
            if event == "auth:required", let clientSecret = host.clientSecret {
                answerSecretRequest(from: frameURL, with: clientSecret)
                return
            }
            host.onMessage(body, responder)
        }

        private func answerSecretRequest(from frameURL: URL?, with clientSecret: String) {
            guard isLoadedPage(frameURL) else {
                Logger.checkout.warning(LogEvents.bridgeInboundIgnored, attributes: attributes(["reason": "foreign-page"]))
                return
            }
            secretRequest = .received
            responder.send(BridgeReply(event: "auth:set", error: nil, clientSecret: clientSecret))
        }

        private func watchForSecretRequest(from url: URL?) {
            guard host.clientSecret != nil, isLoadedPage(url), case .pending = secretRequest else { return }
            let wait = waitForSecretRequest
            secretRequest = .watched(Task { [weak self] in
                do { try await wait() } catch { return }
                guard !Task.isCancelled, let self else { return }
                Logger.checkout.error(LogEvents.authNotRequested, attributes: attributes(for: url))
            })
        }

        private func isLoadedPage(_ url: URL?) -> Bool {
            guard let url, let page = loadedURL.flatMap(URL.init(string:)) else { return false }
            return NavigationPolicy.isSameLocation(url, page)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            guard let url = navigationAction.request.url else {
                Logger.checkout.warning(LogEvents.webviewNavigationBlocked, attributes: attributes(["reason": "missing-url"]))
                return .cancel
            }
            let targetIsMainFrame = navigationAction.targetFrame?.isMainFrame
            switch host.navigationPolicy.decision(
                for: url,
                targetIsMainFrame: targetIsMainFrame,
                linkActivated: navigationAction.navigationType == .linkActivated
            ) {
            case .allow:
                return .allow
            case .openExternally(let url):
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
                return .cancel
            case .cancel:
                Logger.checkout.warning(LogEvents.webviewNavigationBlocked, attributes: attributes([
                    "scheme": url.scheme ?? "",
                    "host": url.host ?? "",
                    "mainFrame": String(targetIsMainFrame ?? true)
                ]))
                return .cancel
            }
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = navigationAction.request.url,
               case .openExternally(let url) = host.navigationPolicy.decision(for: url, targetIsMainFrame: nil, linkActivated: false) {
                UIApplication.shared.open(url)
            }
            return nil
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse
        ) async -> WKNavigationResponsePolicy {
            guard navigationResponse.isForMainFrame,
                  let statusCode = (navigationResponse.response as? HTTPURLResponse)?.statusCode
            else { return .allow }
            if statusCode >= 400 {
                Logger.checkout.error(LogEvents.webviewHttpError, attributes: attributes(["statusCode": String(statusCode)]))
            }
            if let message = loadFailureGate.reportOnce(forHTTPStatus: statusCode) {
                host.onLoadFailure?(message, statusCode)
                return .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            Logger.checkout.debug(LogEvents.webviewNavigationStart, attributes: attributes(for: webView.url))
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            Logger.checkout.debug(LogEvents.webviewNavigationCommit, attributes: attributes(for: webView.url))
            responder.forgetPendingRequests()
            secretRequest = .pending
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            didFinishLoading(webView.url)
        }

        func didFinishLoading(_ url: URL?) {
            reloadedAfterTermination = false
            var attributes = self.attributes(for: url)
            if let loadStartedAt {
                let milliseconds = Int(Date().timeIntervalSince(loadStartedAt) * 1000)
                attributes["durationMs"] = String(milliseconds)
                self.loadStartedAt = nil
            }
            Logger.checkout.info(LogEvents.webviewLoadSuccess, attributes: attributes)
            watchForSecretRequest(from: url)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            reportLoadFailure(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            reportLoadFailure(error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            Logger.checkout.error(LogEvents.webviewProcessTerminated, attributes: attributes(for: webView.url))
            processDidTerminate { load($0, in: webView) }
        }

        func processDidTerminate(reload: (String) -> Void) {
            guard host.reloadsAfterProcessTermination else { return }
            host.onPageClosed?(responder)
            guard !reloadedAfterTermination else {
                if let message = loadFailureGate.reportOnce(message: "The web content process ended again before the page loaded") {
                    host.onLoadFailure?(message, nil)
                }
                return
            }
            reloadedAfterTermination = true
            reload(host.url)
        }

        private func reportLoadFailure(_ error: Error) {
            let nsError = error as NSError
            let attributes = self.attributes([
                "errorDomain": nsError.domain,
                "errorCode": String(nsError.code),
                "error": nsError.localizedDescription
            ])
            if nsError.code == NSURLErrorCancelled {
                Logger.checkout.debug(LogEvents.webviewLoadCancelled, attributes: attributes)
            } else {
                Logger.checkout.error(LogEvents.webviewLoadError, attributes: attributes)
            }
            guard let message = loadFailureGate.reportOnce(for: error) else { return }
            host.onLoadFailure?(message, nil)
        }

        func webView(
            _ webView: WKWebView,
            requestMediaCapturePermissionFor origin: WKSecurityOrigin,
            initiatedByFrame frame: WKFrameInfo,
            type: WKMediaCaptureType,
            decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
        ) {
            let requester = frame.securityOrigin
            let decision = host.mediaCaptureDecision(
                for: type,
                originProtocol: requester.protocol,
                originHost: requester.host
            )
            let attributes = attributes([
                "type": Self.name(of: type),
                "decision": decision == .grant ? "grant" : "prompt",
                "originHost": requester.host,
                "mainFrame": String(frame.isMainFrame)
            ])
            if host.allowsMediaCapture, type == .camera, decision != .grant {
                Logger.checkout.warning(LogEvents.webviewMediaPermissionUntrustedOrigin, attributes: attributes)
            } else {
                Logger.checkout.debug(LogEvents.webviewMediaPermission, attributes: attributes)
            }
            decisionHandler(decision)
        }

        private static func name(of type: WKMediaCaptureType) -> String {
            switch type {
            case .camera: "camera"
            case .microphone: "microphone"
            case .cameraAndMicrophone: "cameraAndMicrophone"
            @unknown default: "unknown"
            }
        }

        private func attributes(for url: URL?) -> [String: String] {
            attributes(["host": url?.host ?? "", "path": url?.path ?? ""])
        }

        private func attributes(_ extra: [String: String]) -> [String: String] {
            host.logAttributes.merging(extra) { _, new in new }
        }
    }
}
