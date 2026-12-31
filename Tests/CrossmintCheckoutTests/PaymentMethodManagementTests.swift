//
//  PaymentMethodManagementTests.swift
//  CrossmintCheckoutTests
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation
import JavaScriptCore
import SwiftUI
import Testing
@testable import CrossmintCheckout

private let JWT = "header.buyer.signature"
private let ADDRESS = CheckoutBillingAddress(
    country: .US, line1: "1 Main St", city: "Miami", stateOrRegion: "FL", postalCode: "33101"
)
private let CARD_JSON = """
{"type":"card","paymentMethodId":"pm-1","card":{"source":{"id":"token"},"brand":"visa","last4":"4242",\
"expiration":{"month":"03","year":"2030"},"billing":{"name":"","address":{"country":"US","line1":"1 Main St",\
"city":"Miami","stateOrRegion":"FL","postalCode":"33101"}}}}
"""
private let CARD = CheckoutCard(
    id: "pm-1",
    brand: .visa,
    last4: "4242",
    expiration: CheckoutCard.Expiration(month: 3, year: 2030),
    cardholderName: nil,
    billingAddress: ADDRESS,
    imageURL: nil,
    isDefault: false
)

private typealias Submit = Task<Result<CheckoutCard, CheckoutCardSubmitError>, Never>

@MainActor
private final class HostedForm {
    let controller: CrossmintPaymentMethodManagementController
    let view: CrossmintPaymentMethodManagement
    private(set) var page = BridgeResponder()
    private(set) var received: [(event: String, data: [String: Any])] = []

    init(
        billingAddress: CheckoutBillingAddressCollection = .collected(),
        waitForTimeout: @escaping @Sendable () async throws -> Void = { try await Task.sleep(nanoseconds: .max) }
    ) {
        controller = CrossmintPaymentMethodManagementController(waitForTimeout: waitForTimeout)
        view = CrossmintPaymentMethodManagement(
            apiKey: "ck_staging_test", jwt: JWT, controller: controller, billingAddress: billingAddress
        )
        openPage()
    }

    func openPage() {
        page = BridgeResponder()
        page.runScript = { [weak self] script in
            let javaScript = try #require(JSContext())
            javaScript.evaluateScript("var received; var window = { onMessageFromRN: (text) => { received = text; } };")
            javaScript.evaluateScript(script)
            let text = try #require(javaScript.objectForKeyedSubscript("received")?.toString())
            let message = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            self?.received.append((try #require(message["event"] as? String), try #require(message["data"] as? [String: Any])))
        }
        hosted.onUpdate?()
        hosted.onPageOpened?(page)
    }

    var hosted: HostedWebView {
        view.hostedWebView(for: URL(string: "https://staging.crossmint.com/sdk/unstable/payment-method-management")!)
    }

    func send(_ event: String, _ data: String = "{}") {
        view.handle(#"{"event":"\#(event)","data":\#(data)}"#, from: page)
    }

    func becomeReady() async {
        send("auth:required")
        await receive("handshakeRequest")
        send("payment-method:change", #"{"mode":"new","empty":false,"complete":true}"#)
    }

    @discardableResult
    func receive(_ event: String) async -> [String: Any] {
        for _ in 0..<100_000 {
            if let message = received.last(where: { $0.event == event }) { return message.data }
            await Task.yield()
        }
        Issue.record("The page never got \(event)")
        return [:]
    }

    func forgetReceived() {
        received = []
    }

    func submit() -> Submit {
        Task { [controller] in
            do throws(CheckoutCardSubmitError) {
                return .success(try await controller.submit())
            } catch {
                return .failure(error)
            }
        }
    }

    func answer(_ requestId: Any?, _ result: String) {
        send("payment-method:result", #"{"requestId":"\#(requestId as? String ?? "")","result":\#(result)}"#)
    }
}

private extension Result {
    var failure: Failure? {
        guard case .failure(let error) = self else { return nil }
        return error
    }
}

private func query(_ url: URL) throws -> [String: String] {
    let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
}

// MARK: - Page URL

@MainActor
@Test(arguments: [
    (CheckoutBillingAddressCollection.collected(), #"{"billingDetails":{"address":{"line2":"optional"}}}"#, String?.none),
    (
        .collected(prefill: CheckoutBillingAddressPrefill(country: .BR, city: "Recife"), line2: .hidden),
        #"{"billingDetails":{"address":{"line2":"hidden"}}}"#,
        #"{"billingDetails":{"address":{"city":"Recife","country":"BR"}}}"#
    ),
    (.supplied { ADDRESS }, #"{"billingDetails":{"address":false}}"#, nil),
    (.omitted, #"{"billingDetails":{"address":false}}"#, nil)
])
func formUrlDescribesTheBillingAddress(
    collection: CheckoutBillingAddressCollection, fields: String, defaults: String?
) throws {
    let view = CrossmintPaymentMethodManagement(
        apiKey: "ck_staging_test", jwt: JWT, controller: CrossmintPaymentMethodManagementController(), billingAddress: collection
    )

    let sent = try query(view.generatePageUrl())

    #expect(sent["fields"] == fields)
    #expect(sent["defaultValues"] == defaults)
}

@MainActor
@Test(arguments: [(CheckoutCardMode.newCard, #"["new"]"#), (.savedOrNewCard, #"["new","existing"]"#)])
func formUrlLeavesTheSubmitToTheAppAndHoldsNoToken(mode: CheckoutCardMode, modes: String) throws {
    let view = CrossmintPaymentMethodManagement(
        apiKey: "ck_staging_test", jwt: JWT, controller: CrossmintPaymentMethodManagementController(), mode: mode
    )

    let url = try view.generatePageUrl()

    #expect(try query(url)["allowedModes"] == modes)
    #expect(try query(url)["auth"] == "message")
    #expect(try query(url)["hideSubmitButton"] == "true")
    #expect(try query(url)["hostShowsSubmitErrors"] == "true")
    #expect(!url.absoluteString.contains("buyer"))
}

@MainActor
@Test(arguments: [(CheckoutLocale.frCA, "fr-CA"), (nil, nil)])
func formUrlCarriesTheLocaleOnlyWhenSet(locale: CheckoutLocale?, param: String?) throws {
    let view = CrossmintPaymentMethodManagement(
        apiKey: "ck_staging_test", jwt: JWT, controller: CrossmintPaymentMethodManagementController(), locale: locale
    )

    #expect(try query(view.generatePageUrl())["locale"] == param)
}

@MainActor
@Test(arguments: [(ColorScheme.light, "#000000"), (.dark, "#FFFFFF")])
func formUrlResolvesAppearanceColorsForTheColorScheme(colorScheme: ColorScheme, expected: String) throws {
    let dynamic = UIColor { $0.userInterfaceStyle == .dark ? .white : .black }
    let view = CrossmintPaymentMethodManagement(
        apiKey: "ck_staging_test",
        jwt: JWT,
        controller: CrossmintPaymentMethodManagementController(),
        appearance: CheckoutAppearance(variables: CheckoutAppearanceVariables(
            colors: CheckoutVariablesColorStyle(backgroundPrimary: .uiColor(dynamic))
        ))
    )

    let appearance = try query(view.generatePageUrl(colorScheme: colorScheme))["appearance"]

    #expect(appearance == #"{"variables":{"colors":{"backgroundPrimary":"\#(expected)"}}}"#)
}

@MainActor
@Test func formUrlNeedsAToken() {
    let view = CrossmintPaymentMethodManagement(
        apiKey: "ck_staging_test", jwt: "", controller: CrossmintPaymentMethodManagementController()
    )

    #expect(throws: CheckoutError.invalidConfiguration("jwt is required")) { try view.generatePageUrl() }
}

// MARK: - Sign-in

@MainActor
@Test func formGetsTheTokenAndTheHandshake() async {
    let form = HostedForm()

    form.send("auth:required")
    await form.receive("handshakeRequest")
    form.send("handshakeResponse", #"{"requestVerificationId":"page-id"}"#)
    let complete = await form.receive("handshakeComplete")

    #expect(form.received.map(\.event) == ["auth:set", "handshakeRequest", "handshakeComplete"])
    #expect(form.received.first?.data["jwt"] as? String == JWT)
    #expect(complete["requestVerificationId"] as? String == "page-id")
}

// MARK: - State

@MainActor
@Test(arguments: [
    (#"{"mode":"new","empty":true,"complete":false}"#, CheckoutCardFormState.newCard(.empty), false),
    (#"{"mode":"new","empty":false,"complete":false}"#, .newCard(.incomplete), false),
    (#"{"mode":"new","empty":false,"complete":true}"#, .newCard(.complete), true),
    (#"{"mode":"existing","empty":false,"complete":true}"#, .savedCard, true)
])
func stateFollowsTheForm(change: String, state: CheckoutCardFormState, canSubmit: Bool) {
    let form = HostedForm()
    form.send("auth:required")

    form.send("payment-method:change", change)

    #expect(form.controller.state == state)
    #expect(form.controller.canSubmit == canSubmit)
}

@MainActor
@Test func aPageThatGoesAwayKeepsTheStateOfItsReplacement() async {
    let form = HostedForm()
    await form.becomeReady()
    let oldPage = form.page

    form.openPage()
    await form.becomeReady()
    form.hosted.onPageClosed?(oldPage)

    #expect(form.controller.state == .newCard(.complete))
}

@MainActor
@Test(arguments: [(Int?.none, true), (503, true), (403, false)])
func aLoadFailureStaysUntilANewPageOpens(statusCode: Int?, retriable: Bool) {
    let form = HostedForm()

    form.hosted.onLoadFailure?("down", statusCode)
    form.hosted.onPageClosed?(form.page)
    #expect(form.controller.state == .unavailable(retriable: retriable, message: "down"))

    form.openPage()
    #expect(form.controller.state == .loading)
}

// MARK: - Submit

@MainActor
@Test(arguments: [
    (#"{"status":"saved","paymentMethod":\#(CARD_JSON)}"#, Result<CheckoutCard, CheckoutCardSubmitError>.success(CARD), String?.none),
    (#"{"status":"selected","paymentMethod":\#(CARD_JSON)}"#, .success(CARD), nil),
    (#"{"status":"invalid","code":"incomplete_card","message":"Check"}"#, .failure(.invalid(.card, message: "Check")), "Check"),
    (#"{"status":"invalid","code":"invalid_billing_address","message":"Check"}"#, .failure(.invalid(.billingAddress, message: "Check")), "Check"),
    (#"{"status":"invalid","code":"new_code","message":"Check"}"#, .failure(.invalid(.unknown, message: "Check")), "Check"),
    (#"{"status":"failed","code":"save_failed","message":"Declined"}"#, .failure(.failed(message: "Declined")), "Declined"),
    (#"{"status":"unavailable","code":"not_ready","message":"Wait"}"#, .failure(.notReady), "The card form is not ready. Try again."),
    (#"{"status":"new_status","message":"New"}"#, .failure(.failed(message: "New")), "New"),
    (#"{"status":"saved"}"#, .failure(.failed(message: "The card form gave an unexpected answer. Try again.")), "The card form gave an unexpected answer. Try again.")
])
func submitReturnsTheAnswerOfTheForm(answer: String, outcome: Result<CheckoutCard, CheckoutCardSubmitError>, buyerText: String?) async {
    let form = HostedForm()
    await form.becomeReady()

    let submit = form.submit()
    form.answer(await form.receive("payment-method:submit")["requestId"], answer)

    let result = await submit.value
    #expect(result == outcome)
    #expect(result.failure?.localizedDescription == buyerText)
    #expect(!form.controller.isSubmitting)
}

@MainActor
@Test func submitThrowsBeforeTheFormIsReady() async {
    #expect(await HostedForm().submit().value == .failure(.notReady))
}

@MainActor
@Test func aSecondSubmitSharesTheAnswerOfTheFirst() async {
    let form = HostedForm()
    await form.becomeReady()

    let first = form.submit()
    let second = form.submit()
    let requestId = await form.receive("payment-method:submit")["requestId"]
    #expect(!form.controller.canSubmit)
    form.answer(requestId, #"{"status":"saved","paymentMethod":\#(CARD_JSON)}"#)

    #expect(await first.value == .success(CARD))
    #expect(await second.value == .success(CARD))
    #expect(form.received.filter { $0.event == "payment-method:submit" }.count == 1)
}

@MainActor
@Test(arguments: [true, false])
func aPageThatReloadsOrClosesCancelsTheSubmit(reloads: Bool) async {
    let form = HostedForm()
    await form.becomeReady()

    let submit = form.submit()
    await form.receive("payment-method:submit")
    if reloads { form.send("auth:required") } else { form.hosted.onPageClosed?(form.page) }

    #expect(await submit.value == .failure(.cancelled))
    #expect(form.controller.state == .loading)
}

@MainActor
@Test func aCrashedPageGoesBackToLoading() {
    let form = HostedForm()
    let coordinator = HostedWebView.Coordinator(host: form.hosted)
    let pageUrl = URL(string: form.hosted.url)
    coordinator.receive(#"{"event":"auth:required","data":{}}"#, frameURL: pageUrl, isMainFrame: true)
    coordinator.receive(
        #"{"event":"payment-method:change","data":{"mode":"existing","empty":true,"complete":true}}"#,
        frameURL: pageUrl,
        isMainFrame: true
    )
    #expect(form.controller.state == .savedCard)

    coordinator.processDidTerminate { _ in }

    #expect(form.controller.state == .loading)
}

@MainActor
@Test func aLateAnswerDoesNotEndTheNextSubmit() async {
    let (timeouts, timeout) = AsyncStream.makeStream(of: Void.self)
    let form = HostedForm(waitForTimeout: { for await _ in timeouts { return } })
    await form.becomeReady()

    let submit = form.submit()
    let requestId = await form.receive("payment-method:submit")["requestId"]
    timeout.yield()
    #expect(await submit.value == .failure(.timedOut))

    form.forgetReceived()
    let next = form.submit()
    let nextRequestId = await form.receive("payment-method:submit")["requestId"]
    form.answer(requestId, #"{"status":"saved","paymentMethod":\#(CARD_JSON)}"#)
    form.answer(nextRequestId, #"{"status":"failed","message":"Declined"}"#)
    #expect(await next.value == .failure(.failed(message: "Declined")))
}

@MainActor
@Test func submitReadsTheSuppliedAddressEachTime() async {
    var address: CheckoutBillingAddress?
    let form = HostedForm(billingAddress: .supplied { address })
    await form.becomeReady()

    func submittedAddress() async -> [String: String]? {
        form.forgetReceived()
        let submit = form.submit()
        let request = await form.receive("payment-method:submit")
        form.answer(request["requestId"], #"{"status":"failed","message":""}"#)
        _ = await submit.value
        return (request["billingDetails"] as? [String: Any])?["address"] as? [String: String]
    }

    #expect(await submittedAddress() == [:])
    address = ADDRESS
    #expect(await submittedAddress() == [
        "country": "US", "line1": "1 Main St", "city": "Miami", "stateOrRegion": "FL", "postalCode": "33101"
    ])
}
