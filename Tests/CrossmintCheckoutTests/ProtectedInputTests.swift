//
//  ProtectedInputTests.swift
//  CrossmintCheckoutTests
//
//  Created by Tomás Martins on 12/30/26.
//

import SwiftUI
import Testing
import WebKit
@testable import CrossmintCheckout

private let JWT = "header.buyer.signature"
private let API_KEY = "ck_staging_test"
private let PASSWORD_JSON = """
{"key":"password","label":"Password","required":true,"handling":"protected","input":{"kind":"text","display":"masked"}}
"""

private func decodeField(_ json: String = PASSWORD_JSON) throws -> ProtectedInputField {
    try JSONDecoder().decode(ProtectedInputField.self, from: Data(json.utf8))
}

@MainActor
private func makeView(
    apiKey: String = API_KEY,
    jwt: String = JWT,
    field: String = PASSWORD_JSON,
    controller: CrossmintProtectedInputController = CrossmintProtectedInputController(),
    isInvalid: Bool = false,
    appearance: CheckoutAppearance? = nil
) throws -> CrossmintProtectedInput {
    CrossmintProtectedInput(
        apiKey: apiKey, jwt: jwt, field: try decodeField(field), controller: controller, isInvalid: isInvalid, appearance: appearance
    )
}

private func query(_ url: URL) throws -> [String: String] {
    let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
}

private func object(_ json: String?) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: Data((json ?? "").utf8)) as? NSDictionary)
}

@MainActor
private final class HostedField {
    let controller: CrossmintProtectedInputController
    private(set) var received: [(event: String, data: [String: Any])] = []
    private let url: URL
    private let coordinator: HostedWebView.Coordinator

    init(
        waitForTimeout: @escaping @Sendable () async throws -> Void = { try await Task.sleep(nanoseconds: .max) },
        waitForRetry: @escaping @Sendable () async throws -> Void = {}
    ) throws {
        controller = CrossmintProtectedInputController(waitForTimeout: waitForTimeout, waitForRetry: waitForRetry)
        let view = try makeView(controller: controller)
        url = try view.generatePageUrl()
        coordinator = HostedWebView.Coordinator(host: view.hostedWebView(for: url))
        coordinator.responder.runScript = { [weak self] script in
            let line = try #require(script.components(separatedBy: "const message = ").last?.components(separatedBy: ";\n").first)
            let message = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            self?.received.append((try #require(message["event"] as? String), try #require(message["data"] as? [String: Any])))
        }
        coordinator.host.onUpdate?()
    }

    func send(_ event: String, _ data: String) {
        coordinator.receive(#"{"event":"\#(event)","data":\#(data)}"#, frameURL: url, isMainFrame: true)
    }

    func becomeReady() {
        send("ui:height.changed", #"{"height":58}"#)
    }

    func openNewDocument() {
        coordinator.webView(WKWebView(), didCommit: nil)
    }

    func close() {
        coordinator.host.onPageClosed?(coordinator.responder)
    }

    func failToLoad() {
        coordinator.host.onLoadFailure?("down", nil)
    }

    func loseThePage() {
        coordinator.responder.runScript = { _ in throw WKError(.webViewInvalidated) }
    }

    func update(jwt: String = JWT, isEnabled: Bool = true, isInvalid: Bool = false) throws {
        coordinator.host = try makeView(jwt: jwt, controller: controller, isInvalid: isInvalid).hostedWebView(for: url, isEnabled: isEnabled)
        coordinator.host.onUpdate?()
    }

    @discardableResult
    func receive(_ event: String, count: Int = 1) async -> [String: Any] {
        for _ in 0..<100_000 {
            let messages = received.filter { $0.event == event }
            if messages.count >= count { return messages[count - 1].data }
            await Task.yield()
        }
        Issue.record("The page never got \(count) of \(event)")
        return [:]
    }

    func collect(expiresAt: Date? = nil) -> Task<Result<String, ProtectedInputError>, Never> {
        Task { [controller] in
            do throws(ProtectedInputError) {
                return .success(try await controller.collect(expiresAt: expiresAt))
            } catch {
                return .failure(error)
            }
        }
    }

    func answer(_ requestId: Any?, _ result: String) {
        send("protected-input:result", #"{"requestId":"\#(requestId as? String ?? "")","result":\#(result)}"#)
    }
}

private let COLLECTED = #"{"status":"collected","input":{"protectedInputId":"input-1"}}"#
private let FIELD_LOADING = #"{"status":"unavailable","code":"collector_unavailable","message":"m"}"#

// MARK: - Field

@MainActor
@Test(arguments: [
    #"{"kind":"text","display":"masked","autoComplete":"current-password"}"#,
    #"{"kind":"integer"}"#,
    #"{"kind":"later-kind","hint":null,"limits":{"max":12,"step":0.5,"strict":true},"units":["a+b & c/d","é"]}"#
])
func fieldReachesThePageWithTheSettingsItCameWithAndNothingElse(input: String) throws {
    let known = #""key":"k","label":"A+B & 1/2","required":false,"handling":"protected","input":\#(input)"#

    let sent = try query(makeView(field: #"{\#(known),"value":"private"}"#).generatePageUrl())["field"]

    #expect(try object(sent) == object("{\(known)}"))
}

@Test(arguments: [true, false])
func fieldDescribesItselfToTheApp(isRequired: Bool) throws {
    let field = try decodeField("""
    {"key":"code","label":"Code","required":\(isRequired),"handling":"protected","input":{"kind":"text"}}
    """)

    #expect(field.id == "code")
    #expect(field.key == "code")
    #expect(field.label == "Code")
    #expect(field.isRequired == isRequired)
}

@Test func fieldThatTheAppCanReadDoesNotDecode() {
    #expect(throws: DecodingError.self) {
        try decodeField(#"{"key":"email","label":"Email","required":true,"handling":"standard","input":{"kind":"text"}}"#)
    }
}

// MARK: - Page URL

@MainActor
@Test func protectedInputUrlHoldsOnlyTheField() throws {
    let url = try makeView().generatePageUrl()

    #expect(url.host == "staging.crossmint.com")
    #expect(url.path == "/sdk/unstable/protected-input")
    #expect(try Array(query(url).keys) == ["field"])
    #expect(!url.absoluteString.contains("buyer"))
    #expect(!url.absoluteString.contains(API_KEY))
}

@MainActor
@Test func protectedInputUrlCarriesTheAppearanceForTheColorSchemeAtLoad() throws {
    let view = try makeView(appearance: CheckoutAppearance(
        variables: CheckoutAppearanceVariables(colors: CheckoutVariablesColorStyle(textPrimary: .uiColor(.label)))
    ))

    let appearance = try query(view.generatePageUrl(colorScheme: .dark))["appearance"]

    #expect(appearance == ##"{"variables":{"colors":{"textPrimary":"#FFFFFF"}}}"##)
}

@MainActor
@Test(arguments: [("sk_staging_test", JWT, CheckoutError.serverAPIKey), (API_KEY, "", .invalidConfiguration("jwt is required"))])
func protectedInputNeedsAClientKeyAndAToken(apiKey: String, jwt: String, error: CheckoutError) {
    #expect(throws: error) { try makeView(apiKey: apiKey, jwt: jwt).generatePageUrl() }
}

// MARK: - Collect

@MainActor
@Test(arguments: [
    (COLLECTED, .success("input-1")),
    (#"{"status":"invalid","code":"invalid_value","message":"m"}"#, .failure(.invalid)),
    (#"{"status":"unavailable","code":"collection_unavailable","message":"m"}"#, .failure(.unavailable)),
    (#"{"status":"unavailable","code":"reference_expired","message":"m"}"#, .failure(.unavailable)),
    (#"{"status":"superseded","message":"m"}"#, .failure(.cancelled)),
    (#"{"status":"later-status"}"#, .failure(.unavailable)),
    (#"{"status":"collected"}"#, .failure(.unavailable))
] as [(String, Result<String, ProtectedInputError>)])
func collectReturnsTheAnswerOfTheField(answer: String, outcome: Result<String, ProtectedInputError>) async throws {
    let field = try HostedField()
    field.becomeReady()

    let collect = field.collect()
    field.answer(await field.receive("protected-input:collect")["requestId"], answer)

    #expect(await collect.value == outcome)
    #expect(field.controller.isReady)
}

@MainActor
@Test(arguments: [(Date?.none, String?.none), (Date(timeIntervalSince1970: 1_798_761_600), "2027-01-01T00:00:00Z")])
func collectSendsTheCredentialsAndTheExpiryOnlyWhenSet(expiresAt: Date?, sent: String?) async throws {
    let field = try HostedField()
    field.becomeReady()

    let collect = field.collect(expiresAt: expiresAt)
    var request = await field.receive("protected-input:collect")
    field.answer(request.removeValue(forKey: "requestId"), COLLECTED)
    _ = await collect.value

    var expected = ["jwt": JWT, "apiKey": API_KEY]
    expected["expiresAt"] = sent
    #expect(request as? [String: String] == expected)
}

@MainActor
@Test func collectUsesANewTokenWithoutAReload() async throws {
    let field = try HostedField()
    field.becomeReady()

    try field.update(jwt: "header.renewed.signature")
    let collect = field.collect()
    let request = await field.receive("protected-input:collect")
    field.answer(request["requestId"], COLLECTED)

    #expect(await collect.value == .success("input-1"))
    #expect(request["jwt"] as? String == "header.renewed.signature")
}

@MainActor
@Test func collectWaitsForAFieldThatStillLoads() async throws {
    let field = try HostedField()
    field.becomeReady()

    let collect = field.collect()
    for attempt in 1...3 {
        field.answer(await field.receive("protected-input:collect", count: attempt)["requestId"], FIELD_LOADING)
    }
    field.answer(await field.receive("protected-input:collect", count: 4)["requestId"], COLLECTED)

    #expect(await collect.value == .success("input-1"))
}

@MainActor
@Test func aFieldThatStillLoadsGetsTheNewestToken() async throws {
    let field = try HostedField()
    field.becomeReady()

    let collect = field.collect()
    let first = await field.receive("protected-input:collect")
    try field.update(jwt: "header.renewed.signature")
    field.answer(first["requestId"], FIELD_LOADING)
    let second = await field.receive("protected-input:collect", count: 2)
    field.answer(second["requestId"], COLLECTED)

    #expect(await collect.value == .success("input-1"))
    #expect(second["jwt"] as? String == "header.renewed.signature")
}

@MainActor
@Test func aHeightThatNoScreenCanShowDoesNotMakeTheFieldReady() throws {
    let field = try HostedField()

    field.send("ui:height.changed", #"{"height":1e308}"#)

    #expect(!field.controller.isReady)
}

@MainActor
@Test func aSecondCollectSharesTheAnswerOfTheFirst() async throws {
    let field = try HostedField()
    field.becomeReady()

    let first = field.collect()
    let second = field.collect()
    let requestId = await field.receive("protected-input:collect")["requestId"]
    field.answer(requestId, COLLECTED)

    #expect(await first.value == .success("input-1"))
    #expect(await second.value == .success("input-1"))
    #expect(field.received.filter { $0.event == "protected-input:collect" }.count == 1)
}

@MainActor
@Test func collectTimesOutAndTheLateAnswerDoesNotReachTheNextOne() async throws {
    let (timeouts, timeout) = AsyncStream.makeStream(of: Void.self)
    let field = try HostedField(waitForTimeout: { for await _ in timeouts { return } })
    field.becomeReady()

    let late = field.collect()
    let lateId = await field.receive("protected-input:collect")["requestId"]
    timeout.yield()
    #expect(await late.value == .failure(.unavailable))

    let next = field.collect()
    let nextId = await field.receive("protected-input:collect", count: 2)["requestId"]
    field.answer(lateId, #"{"status":"collected","input":{"protectedInputId":"late"}}"#)
    field.answer(nextId, COLLECTED)
    #expect(await next.value == .success("input-1"))
}

// MARK: - Page life

@MainActor
@Test func collectThrowsBeforeTheFieldIsReady() async throws {
    let field = try HostedField()

    #expect(!field.controller.isReady)
    #expect(await field.collect().value == .failure(.unavailable))
}

@MainActor
@Test func collectThrowsWhenThePageDoesNotTakeIt() async throws {
    let field = try HostedField()
    field.becomeReady()
    field.loseThePage()

    #expect(await field.collect().value == .failure(.unavailable))
}

@MainActor
@Test(arguments: [(true, ProtectedInputError.unavailable), (false, .cancelled)])
func aPageThatFailsOrClosesEndsTheCollect(fails: Bool, error: ProtectedInputError) async throws {
    let field = try HostedField()
    field.becomeReady()

    let collect = field.collect()
    await field.receive("protected-input:collect")
    if fails { field.failToLoad() } else { field.close() }

    #expect(await collect.value == .failure(error))
    #expect(!field.controller.isReady)
    #expect(await field.collect().value == .failure(.unavailable))
}

@MainActor
@Test func aReloadCancelsTheCollectAndSendsTheStateAgain() async throws {
    let field = try HostedField()
    try field.update(isEnabled: false, isInvalid: true)
    field.becomeReady()
    await field.receive("protected-input:state")
    let collect = field.collect()
    await field.receive("protected-input:collect")

    field.openNewDocument()
    field.becomeReady()

    #expect(await collect.value == .failure(.cancelled))
    #expect(await field.receive("protected-input:state", count: 2) as? [String: Bool] == ["disabled": true, "invalid": true])
    #expect(field.controller.isReady)
}

@MainActor
@Test func theFieldFollowsTheStateOfTheView() async throws {
    let field = try HostedField()
    field.becomeReady()
    #expect(await field.receive("protected-input:state") as? [String: Bool] == ["disabled": false, "invalid": false])

    try field.update(isInvalid: true)
    #expect(await field.receive("protected-input:state", count: 2) as? [String: Bool] == ["disabled": false, "invalid": true])

    try field.update(isEnabled: false)
    #expect(await field.receive("protected-input:state", count: 3) as? [String: Bool] == ["disabled": true, "invalid": false])
}

private struct Change: Sendable {
    let reloads: Bool
    let view: @MainActor @Sendable (CrossmintProtectedInputController) throws -> CrossmintProtectedInput
}

@MainActor
@Test(arguments: [
    Change(reloads: false) { try makeView(jwt: "header.renewed.signature", controller: $0, isInvalid: true) },
    Change(reloads: true) { try makeView(apiKey: "ck_staging_other", controller: $0) },
    Change(reloads: true) { try makeView(field: PASSWORD_JSON.replacingOccurrences(of: "masked", with: "plain"), controller: $0) },
    Change(reloads: true) { try makeView(controller: $0, appearance: CheckoutAppearance(variables: .init(borderRadius: 20))) },
    Change(reloads: true) { _ in try makeView() }
])
private func onlySomeChangesReloadTheField(change: Change) async throws {
    let controller = CrossmintProtectedInputController()
    let host = UIHostingController(rootView: try makeView(controller: controller))
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
    window.rootViewController = host
    window.makeKeyAndVisible()
    window.layoutIfNeeded()
    let page = try #require(webView(in: window))

    host.rootView = try change.view(controller)
    window.layoutIfNeeded()

    #expect((webView(in: window) !== page) == change.reloads)
}

@MainActor
private func webView(in view: UIView) -> WKWebView? {
    view as? WKWebView ?? view.subviews.lazy.compactMap { webView(in: $0) }.first
}
