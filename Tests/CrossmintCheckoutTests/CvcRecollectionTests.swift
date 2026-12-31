//
//  CvcRecollectionTests.swift
//  CrossmintCheckoutTests
//
//  Created by Tomás Martins on 12/30/26.
//

import SwiftUI
import Testing
import WebKit
@testable import CrossmintCheckout

private let JWT = "header.buyer.signature"

@MainActor
private func makeForm(
    apiKey: String = "ck_staging_test", jwt: String = JWT, appearance: CheckoutAppearance? = nil
) -> CrossmintCvcRecollection {
    CrossmintCvcRecollection(apiKey: apiKey, jwt: jwt, paymentMethodId: "pm-1", appearance: appearance)
}

private func query(_ url: URL) throws -> [String: String] {
    let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
}

@MainActor
private final class HostedForm {
    private(set) var completions = 0
    private(set) var errors: [CvcRecollectionError] = []
    private(set) var scripts: [String] = []
    private let page: URL
    private var coordinator: HostedWebView.Coordinator!

    init() throws {
        page = try makeForm().generatePageUrl()
        let form = makeForm()
            .onComplete { [unowned self] in completions += 1 }
            .onError { [unowned self] in errors.append($0) }
        coordinator = HostedWebView.Coordinator(host: form.hostedWebView(for: page))
        coordinator.responder.runScript = { [weak self] in self?.scripts.append($0) }
    }

    func send(_ event: String, _ data: String = "{}") {
        coordinator.receive(#"{"event":"\#(event)","data":\#(data)}"#, frameURL: page, isMainFrame: true)
    }

    func openNewDocument() {
        coordinator.webView(WKWebView(), didCommit: nil)
    }

    func failToLoad(statusCode: Int?) {
        coordinator.host.onLoadFailure?("down", statusCode)
    }
}

// MARK: - Page URL

@MainActor
@Test func cvcUrlNamesTheCardAndHoldsNoToken() throws {
    let url = try makeForm().generatePageUrl()
    var sent = try query(url)

    #expect(url.host == "staging.crossmint.com")
    #expect(url.path == "/sdk/unstable/cvc-recollection")
    #expect(sent.removeValue(forKey: "sdkMetadata")?.contains("checkout-swift") == true)
    #expect(sent == ["paymentMethodId": "pm-1", "auth": "message", "apiKey": "ck_staging_test"])
    #expect(!url.absoluteString.contains("buyer"))
}

@MainActor
@Test(arguments: [(ColorScheme.light, "#000000"), (.dark, "#FFFFFF")])
func cvcUrlCarriesTheAppearanceForTheColorSchemeAtLoad(colorScheme: ColorScheme, text: String) throws {
    let form = makeForm(appearance: CheckoutAppearance(
        variables: CheckoutAppearanceVariables(colors: CheckoutVariablesColorStyle(textPrimary: .uiColor(.label)))
    ))

    let appearance = try query(form.generatePageUrl(colorScheme: colorScheme))["appearance"]

    #expect(appearance == #"{"variables":{"colors":{"textPrimary":"\#(text)"}}}"#)
}

// MARK: - Page events

private func failure(_ reason: CvcRecollectionError.Reason, retriable: Bool = true) -> CvcRecollectionEvent {
    .failed(CvcRecollectionError(retriable: retriable, reason: reason, message: "m"))
}

@Test(arguments: [
    (#"{"event":"auth:required","data":{}}"#, .credentialsRequired),
    (#"{"event":"ui:height.changed","data":{"height":148.5}}"#, .heightChanged(148.5)),
    (#"{"event":"ui:height.changed","data":{"height":0}}"#, nil),
    (#"{"event":"ui:height.changed","data":{"height":1e308}}"#, nil),
    (#"{"event":"cvc:complete","data":{}}"#, .completed),
    (#"{"event":"cvc:error","data":{"retriable":true,"reason":"widget-unavailable","message":"m"}}"#, failure(.widgetUnavailable)),
    (#"{"event":"cvc:error","data":{"retriable":false,"reason":"invalid-configuration","message":"m"}}"#, failure(.invalidConfiguration, retriable: false)),
    (#"{"event":"cvc:error","data":{"retriable":false,"reason":"invalid-credentials","message":"m"}}"#, failure(.invalidCredentials, retriable: false)),
    (#"{"event":"cvc:error","data":{"retriable":true,"reason":"provider-error","message":"m"}}"#, failure(.providerError)),
    (#"{"event":"cvc:error","data":{"retriable":true,"reason":"verification-refused","message":"m"}}"#, failure(.verificationRefused)),
    (#"{"event":"cvc:error","data":{"retriable":true,"reason":"a-later-reason","message":"m"}}"#, failure(.unknown)),
    (#"{"event":"cvc:error"}"#, .failed(CvcRecollectionError(retriable: false, reason: .unknown, message: ""))),
    (#"{"event":"payment-method:change","data":{}}"#, nil)
] as [(String, CvcRecollectionEvent?)])
func cvcEventsDecode(raw: String, event: CvcRecollectionEvent?) {
    #expect(CvcRecollectionEvent(messageBody: raw) == event)
}

@MainActor
@Test func cvcFormSendsTheTokenEachTimeThePageAsks() async throws {
    let form = try HostedForm()

    for _ in 1...3 { form.send("auth:required") }
    for _ in 0..<100_000 where form.scripts.count < 3 { await Task.yield() }

    #expect(form.scripts.count == 3)
    #expect(form.scripts.allSatisfy { $0.contains(#"{"data":{"jwt":"header.buyer.signature"},"event":"auth:set"}"#) })
}

@MainActor
@Test func cvcFormCompletesOnceForEachPageLoad() throws {
    let form = try HostedForm()

    form.send("cvc:complete")
    form.send("auth:required")
    form.send("cvc:complete")
    #expect(form.completions == 1)

    form.openNewDocument()
    form.send("cvc:complete")
    #expect(form.completions == 2)
    #expect(form.errors.isEmpty)
}

@MainActor
@Test func cvcFormReportsEachFailedAttemptAndThenCompletes() throws {
    let form = try HostedForm()
    let refusal = #"{"retriable":true,"reason":"verification-refused","message":"m"}"#

    form.send("cvc:error", refusal)
    form.send("cvc:error", refusal)
    form.send("cvc:complete")

    #expect(form.errors == Array(repeating: CvcRecollectionError(retriable: true, reason: .verificationRefused, message: "m"), count: 2))
    #expect(form.completions == 1)
}

// MARK: - Load failures

@MainActor
@Test(arguments: [
    (nil, .widgetUnavailable, true),
    (503, .widgetUnavailable, true),
    (404, .invalidConfiguration, false)
] as [(Int?, CvcRecollectionError.Reason, Bool)])
func cvcFormReportsAPageThatDoesNotLoad(statusCode: Int?, reason: CvcRecollectionError.Reason, retriable: Bool) throws {
    let form = try HostedForm()

    form.failToLoad(statusCode: statusCode)

    #expect(form.errors == [CvcRecollectionError(retriable: retriable, reason: reason, message: "down")])
}

@MainActor
@Test func cvcFormReportsEachConfigurationErrorOnce() async {
    let (stream, continuation) = AsyncStream.makeStream(of: CvcRecollectionError.self)
    var errors = stream.makeAsyncIterator()
    let form = { (apiKey: String, jwt: String) in
        makeForm(apiKey: apiKey, jwt: jwt).onError { continuation.yield($0) }
    }
    let host = UIHostingController(rootView: form("sk_staging_test", JWT))
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
    window.rootViewController = host
    window.makeKeyAndVisible()
    window.layoutIfNeeded()

    #expect(await errors.next()?.message == CheckoutError.serverAPIKey.localizedDescription)

    window.rootViewController = UIViewController()
    window.rootViewController = host
    window.layoutIfNeeded()
    host.rootView = form("ck_staging_test", "")

    #expect(await errors.next() == CvcRecollectionError(
        retriable: false, reason: .invalidConfiguration, message: "jwt is required"
    ))
}
