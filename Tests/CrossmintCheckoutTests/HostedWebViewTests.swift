//
//  HostedWebViewTests.swift
//  CrossmintCheckoutTests
//
//  Created by Tomás Martins on 8/20/26.
//

import Foundation
import Testing
import WebKit
@testable import CrossmintCheckout

@MainActor
@Test func loadFailureReachesTheCallbackOnce() throws {
    var messages: [String] = []
    let host = HostedWebView(
        url: "https://staging.crossmint.com/sdk/unstable/identity-verification",
        navigationPolicy: .crossmintMainFrame(resolvedHost: "staging.crossmint.com"),
        onLoadFailure: { message, _ in messages.append(message) }
    )
    let coordinator = HostedWebView.Coordinator(host: host)
    let webView = WKWebView()
    let failure = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
    coordinator.webView(webView, didFailProvisionalNavigation: nil, withError: failure)
    coordinator.webView(webView, didFail: nil, withError: failure)
    #expect(messages == [failure.localizedDescription])
}

@MainActor
@Test func cancelledNavigationDoesNotReachTheCallback() throws {
    var messages: [String] = []
    let host = HostedWebView(
        url: "https://staging.crossmint.com/sdk/unstable/identity-verification",
        navigationPolicy: .crossmintMainFrame(resolvedHost: "staging.crossmint.com"),
        onLoadFailure: { message, _ in messages.append(message) }
    )
    let coordinator = HostedWebView.Coordinator(host: host)
    let webView = WKWebView()
    coordinator.webView(webView, didFailProvisionalNavigation: nil, withError: NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled))
    #expect(messages.isEmpty)
}

@MainActor
@Test func processTerminationNeitherReloadsNorReportsUnlessTheViewReloads() {
    var reloads = 0
    var messages: [String] = []
    let coordinator = HostedWebView.Coordinator(host: HostedWebView(
        url: "https://staging.crossmint.com/sdk/unstable/identity-verification",
        navigationPolicy: .crossmintMainFrame(resolvedHost: "staging.crossmint.com"),
        onLoadFailure: { message, _ in messages.append(message) }
    ))

    coordinator.processDidTerminate { _ in reloads += 1 }
    coordinator.processDidTerminate { _ in reloads += 1 }

    #expect(reloads == 0)
    #expect(messages.isEmpty)
}

@MainActor
private let IDENTITY_HOST = HostedWebView(
    url: "https://staging.crossmint.com/sdk/unstable/identity-verification",
    navigationPolicy: .crossmintMainFrame(resolvedHost: "staging.crossmint.com"),
    allowsMediaCapture: true
)

@MainActor
@Test(arguments: ["staging.crossmint.com", "crossmint.com", "withpersona.com", "inquiry.withpersona.com", "INQUIRY.WithPersona.com"])
func cameraGrantedToCrossmintAndPersona(host: String) {
    #expect(IDENTITY_HOST.mediaCaptureDecision(for: .camera, originProtocol: "https", originHost: host) == .grant)
}

@MainActor
@Test(arguments: ["evil.example.com", "notwithpersona.com", "withpersona.com.evil.example.com", "www.crossmint.com", ""])
func cameraPromptedForOtherHosts(host: String) {
    #expect(IDENTITY_HOST.mediaCaptureDecision(for: .camera, originProtocol: "https", originHost: host) == .prompt)
}

@MainActor
@Test func cameraPromptedForInsecureOrigin() {
    #expect(IDENTITY_HOST.mediaCaptureDecision(for: .camera, originProtocol: "http", originHost: "inquiry.withpersona.com") == .prompt)
}

@MainActor
@Test func microphonePromptedForTrustedHost() {
    #expect(IDENTITY_HOST.mediaCaptureDecision(for: .microphone, originProtocol: "https", originHost: "inquiry.withpersona.com") == .prompt)
    #expect(IDENTITY_HOST.mediaCaptureDecision(for: .cameraAndMicrophone, originProtocol: "https", originHost: "inquiry.withpersona.com") == .prompt)
}

@MainActor
@Test func cameraPromptedWhenMediaCaptureIsOff() {
    let checkout = HostedWebView(
        url: "https://www.crossmint.com/sdk/2024-03-05/embedded-checkout",
        navigationPolicy: .crossmintMainFrame(resolvedHost: "www.crossmint.com")
    )
    #expect(checkout.mediaCaptureDecision(for: .camera, originProtocol: "https", originHost: "www.crossmint.com") == .prompt)
}

@MainActor
@Test func offrampCameraGrantedOnlyToItsPageAndPersona() {
    let page = "https://staging.crossmint.com/sdk/unstable/embedded-offramp"
    let offramp = HostedWebView(url: page, navigationPolicy: .page(URL(string: page)!), allowsMediaCapture: true)
    #expect(offramp.mediaCaptureDecision(for: .camera, originProtocol: "https", originHost: "staging.crossmint.com") == .grant)
    #expect(offramp.mediaCaptureDecision(for: .camera, originProtocol: "https", originHost: "inquiry.withpersona.com") == .grant)
    #expect(offramp.mediaCaptureDecision(for: .camera, originProtocol: "https", originHost: "crossmint.com") == .prompt)
    #expect(offramp.mediaCaptureDecision(for: .camera, originProtocol: "https", originHost: "evil.example.com") == .prompt)
}

private let CHECKOUT = "https://staging.crossmint.com/sdk/2024-03-05/embedded-checkout"
private let AUTH_REQUIRED = #"{"event":"auth:required","data":{}}"#

@MainActor
private func checkoutHost(clientSecret: String?) -> HostedWebView {
    HostedWebView(
        url: "\(CHECKOUT)?orderId=o-1&auth=message",
        navigationPolicy: .crossmintMainFrame(resolvedHost: "staging.crossmint.com"),
        clientSecret: clientSecret
    )
}

private final class LoadCountingWebView: WKWebView {
    private(set) var loads = 0

    override func load(_ request: URLRequest) -> WKNavigation? {
        loads += 1
        return nil
    }
}

@MainActor
@Test(arguments: [
    ("\(CHECKOUT)?orderId=o-1&auth=message", true, "cs-1", true),
    ("\(CHECKOUT)?step=payment", true, "cs-1", true),
    ("https://STAGING.crossmint.com/sdk/2024-03-05/embedded-checkout", true, "cs-1", true),
    (CHECKOUT, true, nil, false),
    (CHECKOUT, false, "cs-1", false),
    ("https://staging.crossmint.com/sdk/unstable/embedded-offramp", true, "cs-1", false),
    ("https://crossmint.com/sdk/2024-03-05/embedded-checkout", true, "cs-1", false),
    ("http://staging.crossmint.com/sdk/2024-03-05/embedded-checkout", true, "cs-1", false),
    ("https://staging.crossmint.com:8443/sdk/2024-03-05/embedded-checkout", true, "cs-1", false),
    ("https://user@staging.crossmint.com/sdk/2024-03-05/embedded-checkout", true, "cs-1", false)
] as [(String, Bool, String?, Bool)])
func onlyTheLoadedCheckoutPageGetsTheClientSecret(frame: String, isMainFrame: Bool, clientSecret: String?, answered: Bool) async throws {
    let host = checkoutHost(clientSecret: clientSecret)
    let coordinator = HostedWebView.Coordinator(host: host)
    coordinator.load(host.url, in: LoadCountingWebView())
    let page = WKWebView()
    coordinator.responder.webView = page
    _ = try await page.evaluateJavaScript("window.received = []; window.onMessageFromRN = (message) => window.received.push(message); true")

    coordinator.receive(AUTH_REQUIRED, frameURL: URL(string: frame), isMainFrame: isMainFrame)
    coordinator.receive(AUTH_REQUIRED, frameURL: URL(string: frame), isMainFrame: isMainFrame)

    let received = try await page.evaluateJavaScript("window.received") as? [String]
    let reply = #"{"data":{"clientSecret":"cs-1"},"event":"auth:set"}"#
    #expect(received == (answered ? [reply, reply] : []))
}

@MainActor
@Test func aChangedClientSecretLoadsTheSameURLAgain() {
    let webView = LoadCountingWebView()
    let coordinator = HostedWebView.Coordinator(host: checkoutHost(clientSecret: "cs-1"))
    coordinator.load(coordinator.host.url, in: webView)

    coordinator.update(to: checkoutHost(clientSecret: "cs-1"), in: webView)
    #expect(webView.loads == 1)

    coordinator.update(to: checkoutHost(clientSecret: "cs-2"), in: webView)
    #expect(webView.loads == 2)

    coordinator.update(to: checkoutHost(clientSecret: "cs-2"), in: webView)
    #expect(webView.loads == 2)
}
