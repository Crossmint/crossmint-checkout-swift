//
//  OrderIntentAPITests.swift
//  CrossmintCheckoutTests
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation
import Testing
@testable import CrossmintCheckout

private let ORDER_INTENT = #"{"orderIntentId":"oi-1","status":"active","rails":[],"expiresAt":"2030-12-31T23:59:59Z"}"#

private let COMMON_HEADERS = [
    "x-api-key": "ck_staging_test",
    "Authorization": "Bearer jwt-1",
    "x-app-identifier": "com.example.app",
    "x-client-name": SDKVersion.name,
    "x-client-version": SDKVersion.version
]

private let JSON_HEADERS = COMMON_HEADERS.merging(["Content-Type": "application/json"]) { $1 }

private func makeAPI(
    environment: CheckoutEnvironment = .staging,
    transport: @escaping HTTPClient.Transport
) -> OrderIntentAPI {
    OrderIntentAPI(
        environment: environment,
        apiKey: "ck_staging_test",
        bundleId: "com.example.app",
        http: HTTPClient(transport: transport)
    )
}

private func makeAPI(
    environment: CheckoutEnvironment = .staging,
    answering body: String,
    status: Int = 200,
    recordingIn requests: LockedValue<[URLRequest]> = LockedValue([])
) -> OrderIntentAPI {
    makeAPI(environment: environment) { request in
        requests.value.append(request)
        let url = try #require(request.url)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
        return (Data(body.utf8), try #require(response))
    }
}

private func orderIntentRequest(amount: Decimal = 150) throws -> OrderIntentRequest {
    OrderIntentRequest(
        cardId: "card-1",
        amount: amount,
        currency: "USD",
        merchant: .init(
            name: "Acme Store",
            url: try #require(URL(string: "https://acme.example.com/shop")),
            countryCode: "US",
            categoryCode: nil
        ),
        description: "Weekly grocery purchases",
        expiresAt: Date(timeIntervalSince1970: 1_924_991_999)
    )
}

private func jsonBody(of request: URLRequest?) throws -> NSDictionary {
    let body = try #require(request?.httpBody)
    return try #require(JSONSerialization.jsonObject(with: body) as? NSDictionary)
}

@Test func registerPutsAnEmptyRequest() async throws {
    let requests = LockedValue<[URLRequest]>([])
    _ = try await makeAPI(answering: #"{"paymentMethodId":"card-1","rails":[]}"#, recordingIn: requests)
        .register(cardId: "card-1", jwt: "jwt-1")

    let request = try #require(requests.value.first)
    #expect(requests.value.count == 1)
    #expect(request.httpMethod == "PUT")
    #expect(request.url?.absoluteString
        == "https://staging.crossmint.com/api/unstable/payment-methods/card-1/order-intent-registration")
    #expect(request.allHTTPHeaderFields == JSON_HEADERS)
    #expect(try jsonBody(of: request) == [:])
}

@Test func createPostsTheOrder() async throws {
    let requests = LockedValue<[URLRequest]>([])
    let intent = try await makeAPI(answering: ORDER_INTENT, status: 201, recordingIn: requests)
        .create(orderIntentRequest(), jwt: "jwt-1")

    let request = try #require(requests.value.first)
    #expect(intent.id == "oi-1")
    #expect(request.httpMethod == "POST")
    #expect(request.url?.absoluteString == "https://staging.crossmint.com/api/unstable/order-intents")
    #expect(request.allHTTPHeaderFields == JSON_HEADERS)
    #expect(try jsonBody(of: request) == [
        "paymentMethodId": "card-1",
        "amount": ["value": "150", "currency": "USD"],
        "merchant": ["name": "Acme Store", "url": "https://acme.example.com/shop", "countryCode": "US"],
        "description": "Weekly grocery purchases",
        "expiresAt": "2030-12-31T23:59:59Z"
    ])
}

@Test(arguments: [
    (19.99, "19.99"),
    (Decimal(string: "0.0001"), "0.0001"),
    (Decimal(string: "1.23455"), "1.2346"),
    (Decimal(string: "1.23454"), "1.2345"),
    (Decimal(string: "99999999999999999999.12345"), "99999999999999999999.1235"),
    (Decimal(string: "1e20"), "100000000000000000000")
] as [(Decimal?, String)])
func createSendsTheAmountAsADecimalString(amount: Decimal?, expected: String) async throws {
    let requests = LockedValue<[URLRequest]>([])
    _ = try await makeAPI(answering: ORDER_INTENT, recordingIn: requests)
        .create(orderIntentRequest(amount: try #require(amount)), jwt: "jwt-1")

    let sent = try jsonBody(of: requests.value.first)["amount"] as? NSDictionary
    #expect(sent?["value"] as? String == expected)
}

@Test func orderIntentGetsById() async throws {
    let requests = LockedValue<[URLRequest]>([])
    let intent = try await makeAPI(environment: .production, answering: ORDER_INTENT, recordingIn: requests)
        .orderIntent("oi-1", jwt: "jwt-1")

    let request = try #require(requests.value.first)
    #expect(intent.id == "oi-1")
    #expect(request.httpMethod == "GET")
    #expect(request.url?.absoluteString == "https://www.crossmint.com/api/unstable/order-intents/oi-1")
    #expect(request.allHTTPHeaderFields == COMMON_HEADERS)
    #expect(request.httpBody == nil)
}

@Test func idsStayInOnePathComponent() async throws {
    let requests = LockedValue<[URLRequest]>([])
    let api = makeAPI(answering: ORDER_INTENT, recordingIn: requests)
    _ = try await api.orderIntent("a/b?c#d%2F é", jwt: "jwt-1")

    #expect(requests.value.first?.url?.absoluteString
        == "https://staging.crossmint.com/api/unstable/order-intents/a%2Fb%3Fc%23d%252F%20%C3%A9")
}

@Test(arguments: [
    (#"[{"rail":"agentic-token","provider":"vic","status":"pending"}]"#, true),
    (#"[{"rail":"agentic-token","provider":"vic","status":"enabled"},{"rail":"agentic-token","provider":"agentpay","status":"pending"}]"#, true),
    (#"[{"rail":"agentic-token","provider":"vic","status":"enabled"}]"#, false),
    (#"[{"rail":"agentic-token","provider":"agentpay","status":"error","error":{"code":"CARD_NOT_ELIGIBLE"}}]"#, false),
    (#"[{"rail":"spt","provider":"stripe","status":"pending"}]"#, false),
    ("[]", false)
])
func registrationIsPendingWhileANetworkRailIs(rails: String, isPending: Bool) async throws {
    let registration = try await makeAPI(answering: #"{"paymentMethodId":"card-1","rails":\#(rails)}"#)
        .register(cardId: "card-1", jwt: "jwt-1")

    #expect(registration.isPending == isPending)
}

@Test(arguments: [
    (
        404,
        #"{"error":true,"message":"Order intent oi-1 was not found","code":"ORDER_INTENT_NOT_FOUND"}"#,
        HTTPFailure(status: 404, code: "ORDER_INTENT_NOT_FOUND", message: "Order intent oi-1 was not found"),
        false
    ),
    (
        400,
        #"{"error":true,"message":["amount is required","expiresAt is required"]}"#,
        HTTPFailure(status: 400, code: nil, message: "amount is required; expiresAt is required"),
        false
    ),
    (403, #"{"message":{"text":"no"},"code":7}"#, HTTPFailure(status: 403, code: nil, message: "HTTP 403"), false),
    (
        503,
        #"{"error":true,"message":"Retry shortly","code":"ORDER_INTENT_PROVIDER_UNAVAILABLE"}"#,
        HTTPFailure(status: 503, code: "ORDER_INTENT_PROVIDER_UNAVAILABLE", message: "Retry shortly"),
        true
    ),
    (502, "<html>Bad Gateway</html>", HTTPFailure(status: 502, code: nil, message: "HTTP 502"), true)
])
func refusedRequestReportsTheServerAnswer(
    status: Int, body: String, expected: HTTPFailure, isTransient: Bool
) async throws {
    let failure = await #expect(throws: HTTPFailure.self) {
        try await makeAPI(answering: body, status: status).orderIntent("oi-1", jwt: "jwt-1")
    }

    #expect(failure == expected)
    #expect(failure?.isTransient == isTransient)
}

@Test(arguments: [URLError.Code.notConnectedToInternet, .timedOut, .cancelled])
func transportFailureIsTransientAndHidesTheURL(code: URLError.Code) async throws {
    let api = makeAPI { _ in
        throw URLError(code, userInfo: [
            NSURLErrorFailingURLStringErrorKey: "https://example.com/secret",
            NSLocalizedDescriptionKey: "Could not open https://example.com/secret"
        ])
    }
    let failure = await #expect(throws: HTTPFailure.self) { try await api.orderIntent("oi-1", jwt: "jwt-1") }

    #expect(failure?.status == nil)
    #expect(failure?.isTransient == true)
    #expect(failure?.message.contains(String(code.rawValue)) == true)
    #expect(!String(reflecting: failure).contains("example.com"))
}

@Test func cancelledTaskThrowsACancellationError() async {
    let api = makeAPI { _ in
        withUnsafeCurrentTask { $0?.cancel() }
        throw URLError(.cancelled)
    }

    await #expect(throws: CancellationError.self) {
        try await Task { try await api.orderIntent("oi-1", jwt: "jwt-1") }.value
    }
}
