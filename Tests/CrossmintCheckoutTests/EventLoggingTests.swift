//
//  EventLoggingTests.swift
//  CrossmintCheckoutTests
//
//  Created by Tomás Martins on 9/14/26.
//

import Foundation
import Testing
import WebKit
@testable import CrossmintCheckout

@MainActor
@Suite(.serialized)
final class EventLoggingTests {
    private let saved = Logger.checkout
    private let spy = MockLoggerProvider()

    init() {
        Logger.checkout = Logger(providers: [spy])
    }

    deinit {
        Logger.checkout = saved
    }

    private func makeCoordinator() -> HostedWebView.Coordinator {
        let host = HostedWebView(
            url: "https://staging.crossmint.com/sdk/unstable/identity-verification",
            navigationPolicy: .crossmintMainFrame(resolvedHost: "staging.crossmint.com"),
            logAttributes: ["surface": "identity-verification"]
        )
        return HostedWebView.Coordinator(host: host)
    }

    @Test(arguments: [
        (NSURLErrorNotConnectedToInternet, LogEvents.webviewLoadError, CheckoutLogLevel.error),
        (NSURLErrorCancelled, LogEvents.webviewLoadCancelled, .debug)
    ])
    func loadFailureLogsByErrorCode(code: Int, event: String, level: CheckoutLogLevel) {
        let failure = NSError(domain: NSURLErrorDomain, code: code)
        makeCoordinator().webView(WKWebView(), didFailProvisionalNavigation: nil, withError: failure)

        let entry = spy.entry(event)
        #expect(entry?.level == level)
        #expect(entry?.attributes?["errorCode"] == String(code))
        #expect(entry?.attributes?["surface"] == "identity-verification")
        #expect(spy.entries.count == 1)
    }

    @Test(arguments: ["0076F3", "#0076F", "#GGGGGG"])
    func invalidHexColorLogsAnErrorAndIsSentAsIs(value: String) throws {
        let color = CheckoutColor.hex(value)

        let entry = spy.entry(LogEvents.appearanceColorInvalid)
        #expect(entry?.level == .error)
        #expect(entry?.attributes?["value"] == value)
        #expect(try color.toJSON() == "\"\(value)\"")
    }

    @Test func validHexColorDoesNotLog() {
        _ = CheckoutColor.hex("#0076F3")

        #expect(spy.entry(LogEvents.appearanceColorInvalid) == nil)
    }

    @Test func loadSuccessLogsTheDuration() {
        let coordinator = makeCoordinator()
        let webView = WKWebView()
        coordinator.load("https://staging.crossmint.com/sdk/unstable/identity-verification", in: webView)
        coordinator.webView(webView, didFinish: nil)

        let entry = spy.entry(LogEvents.webviewLoadSuccess)
        #expect(entry?.level == .info)
        #expect(entry?.attributes?["durationMs"].flatMap(Int.init) != nil)
    }

    @Test func terminatedContentProcessLogsAnError() {
        makeCoordinator().webViewWebContentProcessDidTerminate(WKWebView())

        #expect(spy.entry(LogEvents.webviewProcessTerminated)?.level == .error)
    }

    @Test func orderUpdateLogsTheOrderSummary() {
        let checkout = CrossmintEmbeddedCheckout(apiKey: "ck_staging_test")
        checkout.handle(#"{"event":"order:updated","data":{"order":{"orderId":"o-2","phase":"payment","payment":{"status":"requires-kyc"}},"orderClientSecret":"cs"}}"#, BridgeResponder())
        checkout.handle(#"{"event":"order:updated","data":{"orderClientSecret":"cs"}}"#, BridgeResponder())

        #expect(spy.entry(LogEvents.orderUpdated)?.attributes == [
            "orderId": "o-2", "phase": "payment", "paymentStatus": "requires-kyc", "requiresKyc": "false", "hasClientSecret": "true"
        ])
        #expect(spy.entry(LogEvents.orderUpdatedEmpty)?.level == .warning)
    }

    @Test(arguments: [
        (#"{"event":"kyc:ready"}"#, LogEvents.identityReady, CheckoutLogLevel.info, "credentialsId", "inq-1"),
        (#"{"event":"kyc:completed","data":{"status":"verified"}}"#, LogEvents.identityCompleted, .info, "status", "verified"),
        (#"{"event":"kyc:cancelled"}"#, LogEvents.identityCancelled, .info, "credentialsShape", "persona"),
        (#"{"event":"kyc:error","data":{"retriable":true,"reason":"provider-error","message":"boom"}}"#, LogEvents.identityError, .error, "reason", "provider-error")
    ])
    func identityEventsLog(raw: String, event: String, level: CheckoutLogLevel, key: String, value: String) {
        let credentials = IdentityVerificationCredentials(inquiryId: "inq-1")
        CrossmintIdentityVerification(apiKey: "ck_staging_test", credentials: credentials).handle(raw)

        let entry = spy.entry(event)
        #expect(entry?.level == level)
        #expect(entry?.attributes?[key] == value)
    }

    @Test(arguments: [
        (#"{"event":"offramp:ready"}"#, LogEvents.offrampReady, CheckoutLogLevel.info, "sessionId", "ses-1"),
        (#"{"event":"offramp:status","data":{"status":"reviewing","orderId":"o-1"}}"#, LogEvents.offrampStatusChanged, .info, "status", "reviewing"),
        (#"{"event":"offramp:completed","data":{"orderId":"o-1","txId":"0xhash"}}"#, LogEvents.offrampCompleted, .info, "orderId", "o-1"),
        (#"{"event":"offramp:cancelled"}"#, LogEvents.offrampCancelled, .info, "sessionId", "ses-1"),
        (#"{"event":"offramp:error","data":{"retriable":true,"reason":"provider-error","message":"boom"}}"#, LogEvents.offrampError, .error, "reason", "provider-error")
    ])
    func offrampEventsLogTheSessionButNotItsSecret(raw: String, event: String, level: CheckoutLogLevel, key: String, value: String) {
        CrossmintEmbeddedOfframp(
            apiKey: "ck_staging_test",
            credentials: EmbeddedOfframpCredentials(sessionId: "ses-1", clientSecret: "cs-offramp-secret"),
            payer: EmbeddedOfframpPayer(signAndSendTransaction: { _ in "" })
        ).handle(raw, BridgeResponder())

        let entry = spy.entry(event)
        #expect(entry?.level == level)
        #expect(entry?.attributes?[key] == value)
        #expect(!spy.entries.flatMap { ($0.attributes ?? [:]).values }.contains { $0.contains("cs-offramp-secret") })
    }

    @Test func loadStartLogsHostAndPathWithoutQuery() {
        makeCoordinator().load("https://staging.crossmint.com/sdk/unstable/identity-verification?apiKey=ck_staging_secret", in: WKWebView())

        let entry = spy.entry(LogEvents.webviewLoadStart)
        #expect(entry?.level == .info)
        #expect(entry?.attributes?["host"] == "staging.crossmint.com")
        #expect(entry?.attributes?["path"] == "/sdk/unstable/identity-verification")
        #expect(entry?.attributes?.values.contains { $0.contains("apiKey") } == false)
    }

    @Test func undecodablePayloadLogsTheEventName() {
        #expect(CheckoutEvent(messageBody: #"{"event":"order:creation-failed","data":{"errorMessage":5}}"#) == nil)

        let entry = spy.entry(LogEvents.bridgeInboundDecodeError)
        #expect(entry?.level == .error)
        #expect(entry?.attributes?["event"] == "order:creation-failed")
    }

    @Test func controllerLogsPhaseAndKycTransitionsOnce() throws {
        let controller = CrossmintCheckoutController()
        let update = try orderUpdate(#"{"event":"order:updated","data":{"order":{"orderId":"o-1","phase":"payment","payment":{"status":"requires-kyc","preparation":{"kyc":{"provider":"persona","inquiryId":"inq-1","sessionToken":"tok"}}}}}}"#)

        controller.handle(update)
        controller.handle(update)

        #expect(spy.entries.filter { $0.message == LogEvents.orderPhaseChanged }.count == 1)
        #expect(spy.entries.filter { $0.message == LogEvents.orderKycRequired }.count == 1)
        #expect(spy.entry(LogEvents.orderPhaseChanged)?.attributes == ["orderId": "o-1", "from": "", "to": "payment"])
        #expect(spy.entry(LogEvents.orderKycRequired)?.attributes == [
            "orderId": "o-1", "credentialsId": "inq-1", "credentialsShape": "persona", "hasSessionToken": "true"
        ])
    }

    @Test func sessionCredentialsLogTheIdAndShapeButNoSecrets() throws {
        let controller = CrossmintCheckoutController()
        controller.handle(try orderUpdate(#"{"event":"order:updated","data":{"order":{"orderId":"o-1","payment":{"preparation":{"kyc":{"verificationId":"ver-1","clientSecret":"cs-1","deviceSessionKey":"dsk-1"}}}}}}"#))
        controller.handle(try orderUpdate(#"{"event":"order:updated","data":{"order":{"orderId":"o-1","payment":{"preparation":{"kyc":{"verificationId":"ver-1","clientSecret":"cs-2"}}}}}}"#))
        let credentials = try #require(controller.identityVerificationCredentials)
        CrossmintIdentityVerification(apiKey: "ck_staging_test", credentials: credentials).handle(#"{"event":"kyc:ready"}"#)

        let kycRequired = spy.entries.filter { $0.message == LogEvents.orderKycRequired }
        #expect(kycRequired.count == 2)
        #expect(kycRequired.first?.attributes == [
            "orderId": "o-1", "credentialsId": "ver-1", "credentialsShape": "session"
        ])
        #expect(spy.entry(LogEvents.identityReady)?.attributes == ["credentialsId": "ver-1", "credentialsShape": "session"])
        let logged = spy.entries.flatMap { ($0.attributes ?? [:]).values }
        #expect(!logged.contains { $0.contains("cs-1") || $0.contains("cs-2") || $0.contains("dsk-1") })
    }

    @Test func answeredReplyLogsOnlyAfterThePageRunsIt() async {
        let responder = BridgeResponder()
        responder.runScript = { _ in }
        await responder.answer("crypto:sign-message") { BridgeReply(event: "crypto:sign-message:success", error: nil) }?.value

        #expect(spy.entry(LogEvents.bridgeOutbound)?.level == .info)
        #expect(spy.entry(LogEvents.bridgeOutbound)?.attributes == ["event": "crypto:sign-message:success"])
        #expect(spy.entry(LogEvents.bridgeOutboundError) == nil)
    }

    @Test func answeredReplyAfterTheViewIsGoneLogsAnError() async {
        await BridgeResponder().answer("crypto:sign-message") {
            BridgeReply(event: "crypto:sign-message:failed", error: "locked", rejected: false)
        }?.value

        let entry = spy.entry(LogEvents.bridgeOutboundError)
        #expect(entry?.level == .error)
        #expect(entry?.attributes?["event"] == "crypto:sign-message:failed")
        #expect(spy.entry(LogEvents.bridgeOutbound) == nil)
    }

    @Test func replyWithoutWebViewLogsAWarning() {
        BridgeResponder().send(BridgeReply(event: "crypto:load.success", error: nil))

        let entry = spy.entry(LogEvents.bridgeOutboundDropped)
        #expect(entry?.level == .warning)
        #expect(entry?.attributes == ["event": "crypto:load.success", "reason": "no-web-view"])
    }

    @Test func droppedRailLogsItsIdentityOnly() throws {
        let json = #"""
        {"orderIntentId":"oi-1","status":"active","expiresAt":"2030-12-31T23:59:59Z","rails":[
            {"rail":"agentic-token","provider":"other","status":"active","credentialFormats":["card"],"token":"tok-1"},
            {"rail":"spt","provider":"stripe","status":"active","credentialFormats":["identifier"]}
        ]}
        """#
        _ = try JSONDecoder().decode(OrderIntent.self, from: Data(json.utf8))

        #expect(spy.entries == [.init(
            level: .warning,
            message: LogEvents.orderIntentRailDropped,
            attributes: ["rail": "agentic-token", "provider": "other", "railStatus": "active"]
        )])
    }

    @Test func droppedTicketLogsNoneOfItsValues() throws {
        let json = #"""
        {"orderIntentId":"oi-1","status":"active","expiresAt":"2030-12-31T23:59:59Z","rails":[],
        "verificationConfig":{"environment":"sandbox","publicApiKey":"key-1","allowanceId":"alw-1"}}
        """#
        _ = try JSONDecoder().decode(OrderIntent.self, from: Data(json.utf8))

        #expect(spy.entries == [.init(level: .warning, message: LogEvents.orderIntentTicketDropped, attributes: nil)])
    }

    @Test func unreadableAnswerLogsAnErrorAndIsNotTransient() async throws {
        let url = try #require(URL(string: "https://staging.crossmint.com/api/unstable/order-intents/oi-1"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        let http = HTTPClient { _ in (Data(#"{"status":"active"}"#.utf8), response) }
        let failure = await #expect(throws: HTTPFailure.self) {
            let _: OrderIntent = try await http.send(URLRequest(url: url))
        }

        #expect(failure?.status == 200)
        #expect(failure?.isTransient == false)
        #expect(spy.entry(LogEvents.apiResponseDecodeError)?.level == .error)
        #expect(spy.entry(LogEvents.apiResponseDecodeError)?.attributes?["error"]?.contains("orderIntentId") == true)
    }

    @Test func refusedNetworkCheckLogsItsCodeButNoSecrets() async throws {
        let answers = LockedValue([
            (200, #"{"status":"verification_required","next_action":{"type":"redirect","uri":"https://bank.example.com/page-secret"}}"#),
            (422, #"{"type":"PROVIDER_VERIFICATION_FAILED","title":"alw-secret","detail":"alw-secret"}"#)
        ])
        let error = await networkCheckError { request in
            let (status, body) = answers.value.removeFirst()
            let url = try #require(request.url)
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
            return (Data(body.utf8), try #require(response))
        }

        #expect(error == .notApproved)
        #expect(spy.entries == [
            .init(level: .info, message: LogEvents.cardNetworkCheckStart, attributes: ["network": "mastercard"]),
            .init(level: .warning, message: LogEvents.cardNetworkCheckRequestFailed, attributes: [
                "network": "mastercard", "status": "422", "code": "PROVIDER_VERIFICATION_FAILED"
            ]),
            .init(level: .info, message: LogEvents.cardNetworkCheckFinished, attributes: [
                "network": "mastercard", "outcome": "notApproved"
            ])
        ])
    }

    @Test func failedNetworkCheckHidesTheURLInItsErrorAndLogs() async {
        let error = await networkCheckError { request in
            throw URLError(.timedOut, userInfo: [NSURLErrorFailingURLStringErrorKey: request.url?.absoluteString ?? ""])
        }

        #expect(error == .failed(HTTPFailure(transportError: URLError(.timedOut))))
        #expect(!String(reflecting: error).contains("secret"))
        #expect(spy.entries.filter { $0.message == LogEvents.cardNetworkCheckRequestFailed }.count == 4)
        #expect(!String(reflecting: spy.entries).contains("secret"))
    }

    private func networkCheckError(transport: @escaping HTTPClient.Transport) async -> CardNetworkCheckError? {
        let openPage = AsyncStream<Void> { _ in }
        let check = CardNetworkCheck(
            ticket: CardNetworkTicket(allowanceId: "alw-secret", publicApiKey: "key-secret", isProduction: false),
            http: HTTPClient(transport: transport),
            openPage: { _ in for await _ in openPage {} },
            sleep: { _ in }
        )
        return await #expect(throws: CardNetworkCheckError.self) {
            try await check.run(agentName: "Shopping Agent", locale: nil)
        }
    }

    private nonisolated static let checkoutURL = "https://staging.crossmint.com/sdk/2024-03-05/embedded-checkout?orderId=o-1&auth=message"

    private func makeCheckoutCoordinator(clientSecret: String? = "cs-checkout-secret") -> HostedWebView.Coordinator {
        let coordinator = HostedWebView.Coordinator(host: HostedWebView(
            url: Self.checkoutURL,
            navigationPolicy: .crossmintMainFrame(resolvedHost: "staging.crossmint.com"),
            clientSecret: clientSecret,
            logAttributes: ["surface": "embedded-checkout"]
        ))
        coordinator.load(Self.checkoutURL, in: WKWebView())
        return coordinator
    }

    private func askForTheSecret(_ coordinator: HostedWebView.Coordinator) {
        coordinator.receive(#"{"event":"auth:required","data":{}}"#, frameURL: URL(string: Self.checkoutURL), isMainFrame: true)
    }

    private func watch(of coordinator: HostedWebView.Coordinator) -> Task<Void, Never>? {
        guard case .watched(let watch) = coordinator.secretRequest else { return nil }
        return watch
    }

    private var logsTheSecret: Bool {
        spy.entries.contains { entry in
            ([entry.message] + (entry.attributes ?? [:]).values).contains { $0.contains("cs-checkout-secret") }
        }
    }

    @Test func pageThatNeverAsksForTheSecretLogsOneError() async throws {
        let coordinator = makeCheckoutCoordinator()
        coordinator.waitForSecretRequest = {}

        coordinator.didFinishLoading(URL(string: Self.checkoutURL))
        try await #require(watch(of: coordinator)).value

        let errors = spy.entries.filter { $0.level == .error }
        #expect(errors.map(\.message) == [LogEvents.authNotRequested])
        #expect(errors.first?.attributes == [
            "surface": "embedded-checkout", "host": "staging.crossmint.com", "path": "/sdk/2024-03-05/embedded-checkout"
        ])
    }

    enum WatchEnd: CaseIterable {
        case ask, commit, load, dismantle
    }

    @Test(arguments: WatchEnd.allCases)
    func watchThatEndsEarlyLogsNoError(end: WatchEnd) async throws {
        let coordinator = makeCheckoutCoordinator()
        let webView = WKWebView()
        coordinator.responder.webView = webView
        var resume: CheckedContinuation<Void, Never>?
        coordinator.waitForSecretRequest = { await withCheckedContinuation { resume = $0 } }

        coordinator.didFinishLoading(URL(string: Self.checkoutURL))
        let watch = try #require(watch(of: coordinator))
        while resume == nil { await Task.yield() }
        switch end {
        case .ask: askForTheSecret(coordinator)
        case .commit: coordinator.webView(webView, didCommit: nil)
        case .load: coordinator.load(Self.checkoutURL, in: webView)
        case .dismantle: HostedWebView.dismantleUIView(webView, coordinator: coordinator)
        }
        resume?.resume()
        await watch.value

        #expect(spy.entry(LogEvents.authNotRequested) == nil)
        #expect((spy.entry(LogEvents.bridgeOutbound) != nil) == (end == .ask))
        #expect(!logsTheSecret)
    }

    @Test(arguments: [
        ("cs-checkout-secret", true, checkoutURL),
        (nil, false, checkoutURL),
        ("cs-checkout-secret", false, "https://staging.crossmint.com/signin")
    ] as [(String?, Bool, String)])
    func pageThatAskedOrNeedsNoSecretIsNotWatched(clientSecret: String?, asked: Bool, finished: String) {
        let coordinator = makeCheckoutCoordinator(clientSecret: clientSecret)
        if asked { askForTheSecret(coordinator) }

        coordinator.didFinishLoading(URL(string: finished))

        #expect(watch(of: coordinator) == nil)
    }
}
