//
//  PaymentMethodManagementTests.swift
//  CrossmintCheckoutTests
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation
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
            let line = try #require(script.components(separatedBy: "const message = ").last?.components(separatedBy: ";\n").first)
            let message = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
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
@Test func aPageThatGoesAwayKeepsTheFailure() async {
    let form = HostedForm()
    await form.becomeReady()

    form.hosted.onLoadFailure?("bad key", 403)
    form.hosted.onPageClosed?(form.page)

    #expect(form.controller.state == .unavailable(retriable: false, message: "bad key"))
}

@MainActor
@Test(arguments: [(Int?.none, true), (503, true), (403, false)])
func aLoadFailureTellsWhetherARetryCanWorkUntilANewPageOpens(statusCode: Int?, retriable: Bool) {
    let form = HostedForm()

    form.hosted.onLoadFailure?("down", statusCode)
    #expect(form.controller.state == .unavailable(retriable: retriable, message: "down"))

    form.openPage()
    #expect(form.controller.state == .loading)
}

// MARK: - Submit

@MainActor
@Test(arguments: [
    (#"{"status":"saved","paymentMethod":\#(CARD_JSON)}"#, Result<CheckoutCard, CheckoutCardSubmitError>.success(CARD)),
    (#"{"status":"selected","paymentMethod":\#(CARD_JSON)}"#, .success(CARD)),
    (#"{"status":"invalid","code":"incomplete_card","message":"Check"}"#, .failure(.invalid(.card, message: "Check"))),
    (#"{"status":"invalid","code":"invalid_billing_address","message":"Check"}"#, .failure(.invalid(.billingAddress, message: "Check"))),
    (#"{"status":"invalid","code":"new_code","message":"Check"}"#, .failure(.invalid(.unknown, message: "Check"))),
    (#"{"status":"failed","code":"save_failed","message":"Declined"}"#, .failure(.failed(message: "Declined"))),
    (#"{"status":"unavailable","code":"not_ready","message":"Wait"}"#, .failure(.notReady)),
    (#"{"status":"new_status","message":"New"}"#, .failure(.failed(message: "New"))),
    (#"{"status":"saved"}"#, .failure(.failed(message: "The card form gave an unexpected answer. Try again.")))
])
func submitReturnsTheAnswerOfTheForm(answer: String, outcome: Result<CheckoutCard, CheckoutCardSubmitError>) async {
    let form = HostedForm()
    await form.becomeReady()

    let submit = form.submit()
    form.answer(await form.receive("payment-method:submit")["requestId"], answer)

    #expect(await submit.value == outcome)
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
@Test func aCrashedPageTakesNoSubmitUntilItLoadsAgain() async {
    let form = HostedForm()
    let coordinator = HostedWebView.Coordinator(host: form.hosted)
    form.hosted.onPageOpened?(coordinator.responder)
    form.controller.update(.savedCard, from: coordinator.responder)
    #expect(form.controller.canSubmit)

    coordinator.processDidTerminate { _ in }

    #expect(form.controller.state == .loading)
    #expect(await form.submit().value == .failure(.notReady))
}

@MainActor
@Test func submitTimesOutAndIgnoresTheLateAnswer() async {
    let (timeouts, timeout) = AsyncStream.makeStream(of: Void.self)
    let form = HostedForm(waitForTimeout: { for await _ in timeouts { return } })
    await form.becomeReady()

    let submit = form.submit()
    let requestId = await form.receive("payment-method:submit")["requestId"]
    timeout.yield()
    #expect(await submit.value == .failure(.timedOut))

    form.answer(requestId, #"{"status":"saved","paymentMethod":\#(CARD_JSON)}"#)
    #expect(form.controller.canSubmit)
}

@MainActor
@Test func submitReadsTheSuppliedAddressEachTime() async {
    var address: CheckoutBillingAddress?
    let form = HostedForm(billingAddress: .supplied { address })
    await form.becomeReady()

    func submittedAddress() async -> [String: String]? {
        let submit = form.submit()
        while !form.controller.isSubmitting { await Task.yield() }
        let count = form.received.count
        while form.received.count == count { await Task.yield() }
        let request = form.received.last?.data
        form.answer(request?["requestId"], #"{"status":"failed","message":""}"#)
        _ = await submit.value
        return (request?["billingDetails"] as? [String: Any])?["address"] as? [String: String]
    }

    #expect(await submittedAddress() == [:])
    address = ADDRESS
    #expect(await submittedAddress() == [
        "country": "US", "line1": "1 Main St", "city": "Miami", "stateOrRegion": "FL", "postalCode": "33101"
    ])
}

@Test func theBuyerNeverSeesTheTechnicalFailure() {
    #expect(CheckoutCardSubmitError.failed(message: "Invalid JWT").localizedDescription == "Something went wrong with the card. Try again.")
}
