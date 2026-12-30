//
//  OrderIntentTests.swift
//  CrossmintCheckoutTests
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation
import Testing
@testable import CrossmintCheckout

private let NOW = Date(timeIntervalSince1970: 1_900_000_000)
private let TICKET = CardNetworkTicket(allowanceId: "alw-secret-1", publicApiKey: "key-secret-1", isProduction: false)

private func orderIntent(
    _ rails: [CardRail: OrderIntent.RailStatus],
    ticket: CardNetworkTicket? = TICKET,
    isOpen: Bool = true,
    expiresIn seconds: TimeInterval = 1
) -> OrderIntent {
    OrderIntent(id: "oi-1", isOpen: isOpen, expiresAt: NOW.addingTimeInterval(seconds), rails: rails, ticket: ticket)
}

private func decodedOrderIntent(
    status: String = "active",
    rails: String = "[]",
    verificationConfig: String? = nil,
    expiresAt: String = "2030-03-17T17:46:40.000Z"
) throws -> OrderIntent {
    let ticket = verificationConfig.map { #""verificationConfig":\#($0),"# } ?? ""
    let json = """
    {
        "orderIntentId": "5b0f3f0e-3c55-4c1e-8a4e-0c5f7a0d9b11",
        "paymentMethodId": "9f1a6b2c-3d4e-4f50-9a61-2b3c4d5e6f70",
        "status": "\(status)",
        "amount": {"total": "150.00", "spent": "0.00", "reserved": "0.00", "available": "150.00", "currency": "USD"},
        "merchant": {"name": "Acme Store", "url": "https://acme.example.com", "countryCode": "US"},
        "description": "Weekly grocery purchases",
        "rails": \(rails),
        \(ticket)
        "expiresAt": "\(expiresAt)"
    }
    """
    return try JSONDecoder().decode(OrderIntent.self, from: Data(json.utf8))
}

@Test(arguments: [
    (orderIntent([.visa: .active], isOpen: false), [.mastercard], .expired),
    (orderIntent([.visa: .active], expiresIn: 0), [.mastercard], .expired),
    (orderIntent([.visa: .active], expiresIn: -1), [.mastercard], .expired),
    (orderIntent([.encryptedCard: .active, .mastercard: .active, .visa: .active]), [], .authorized(.visa)),
    (orderIntent([.encryptedCard: .active, .mastercard: .active, .visa: .failed]), [], .authorized(.mastercard)),
    (orderIntent([.encryptedCard: .active, .mastercard: .waitingForVerification]), [.mastercard], .authorized(.encryptedCard)),
    (
        orderIntent([.mastercard: .waitingForVerification, .encryptedCard: .waitingForCvc]),
        [.mastercard],
        .checkWithNetwork(.mastercard, TICKET)
    ),
    (
        orderIntent([.mastercard: .waitingForVerification, .visa: .waitingForVerification]),
        [.mastercard, .visa],
        .checkWithNetwork(.visa, TICKET)
    ),
    (
        orderIntent([.mastercard: .waitingForVerification, .visa: .waitingForVerification]),
        [.mastercard],
        .checkWithNetwork(.mastercard, TICKET)
    ),
    (orderIntent([.visa: .waitingForVerification, .encryptedCard: .waitingForCvc]), [.mastercard], .recollectCvc),
    (
        orderIntent([.mastercard: .waitingForVerification, .encryptedCard: .waitingForCvc], ticket: nil),
        [.mastercard],
        .recollectCvc
    ),
    (orderIntent([.mastercard: .failed, .encryptedCard: .waitingForCvc]), [.mastercard], .recollectCvc),
    (orderIntent([.mastercard: .waitingForVerification], ticket: nil), [.mastercard], .unusable),
    (orderIntent([.mastercard: .waitingForVerification, .encryptedCard: .failed]), [], .unusable),
    (orderIntent([:]), [.visa, .mastercard], .unusable)
] as [(OrderIntent, Set<CardRail>, OrderIntent.NextStep)])
func nextStepFollowsTheRailPolicy(intent: OrderIntent, networks: Set<CardRail>, expected: OrderIntent.NextStep) {
    #expect(intent.nextStep(checking: networks, at: NOW) == expected)
}

@Test func decodesAnOrderIntent() throws {
    let intent = try decodedOrderIntent(
        rails: """
        [
            {"rail": "agentic-token", "provider": "vic", "status": "error", "credentialFormats": ["card"],
             "error": {"code": "CARD_NOT_ELIGIBLE"}},
            {"rail": "agentic-token", "provider": "agentpay", "status": "pending_verification",
             "credentialFormats": ["network-token", "card"]},
            {"rail": "encrypted-card", "status": "pending_cvc_recollection", "credentialFormats": ["card"]}
        ]
        """,
        verificationConfig: #"{"environment": "production", "publicApiKey": "key-1", "allowanceId": "alw-1"}"#
    )

    #expect(intent == OrderIntent(
        id: "5b0f3f0e-3c55-4c1e-8a4e-0c5f7a0d9b11",
        isOpen: true,
        expiresAt: NOW,
        rails: [.visa: .failed, .mastercard: .waitingForVerification, .encryptedCard: .waitingForCvc],
        ticket: CardNetworkTicket(allowanceId: "alw-1", publicApiKey: "key-1", isProduction: true)
    ))
}

@Test(arguments: [("active", true), ("cancelled", false), ("expired", false), ("paused", false)])
func onlyAnActiveOrderIntentIsOpen(status: String, isOpen: Bool) throws {
    #expect(try decodedOrderIntent(status: status).isOpen == isOpen)
}

@Test(arguments: [
    #"{"rail": "agentic-token", "provider": "vic", "status": "active", "credentialFormats": ["network-token"]}"#,
    #"{"rail": "agentic-token", "provider": "vic", "status": "active"}"#,
    #"{"rail": "agentic-token", "provider": "vic", "status": "frozen", "credentialFormats": ["card"]}"#,
    #"{"rail": "agentic-token", "provider": "other", "status": "active", "credentialFormats": ["card"]}"#,
    #"{"rail": "agentic-token", "provider": {"id": "vic"}, "status": "active", "credentialFormats": ["card"]}"#,
    #"{"rail": "bank-transfer", "status": "active", "credentialFormats": ["card"]}"#,
    #"{"rail": "spt", "provider": "stripe", "status": "active", "credentialFormats": ["identifier"]}"#,
    #""agentic-token""#
])
func dropsARailItCannotUse(rail: String) throws {
    let intent = try decodedOrderIntent(
        rails: #"[\#(rail), {"rail": "encrypted-card", "status": "active", "credentialFormats": ["card"]}]"#
    )

    #expect(intent.rails == [.encryptedCard: .active])
}

@Test(arguments: [
    "2030-03-17T17:46:40Z",
    "2030-03-17T17:46:40.000Z",
    "2030-03-17T17:46:40.000000Z",
    "2030-03-17T19:46:40+02:00",
    "2030-03-17T19:46:40.000+02:00"
])
func readsISO8601Expiry(expiresAt: String) throws {
    #expect(try decodedOrderIntent(expiresAt: expiresAt).expiresAt == NOW)
}

@Test func rejectsAnUnreadableExpiry() {
    #expect(throws: DecodingError.self) { try decodedOrderIntent(expiresAt: "tomorrow") }
}

@Test(arguments: [
    #"{"environment": "sandbox", "publicApiKey": "key-1", "allowanceId": "alw-1"}"#,
    #"{"environment": "test", "publicApiKey": "key-1"}"#,
    "null"
])
func decodesWithoutATicketItCannotRead(verificationConfig: String) throws {
    #expect(try decodedOrderIntent(verificationConfig: verificationConfig).ticket == nil)
}

@Test(arguments: [
    { "\($0)" },
    { String(describing: $0) },
    { String(reflecting: $0) },
    { var text = ""; print($0, to: &text); return text },
    { var text = ""; debugPrint($0, to: &text); return text },
    { var text = ""; dump($0, to: &text); return text }
] as [@Sendable (Any) -> String])
func ticketPrintsAsRedacted(text: @Sendable (Any) -> String) {
    let parents: [Any] = [
        TICKET,
        orderIntent([.mastercard: .waitingForVerification]),
        OrderIntent.NextStep.checkWithNetwork(.mastercard, TICKET)
    ]

    for parent in parents {
        let printed = text(parent)
        #expect(printed.contains("redacted"))
        #expect(!printed.contains("secret"))
    }
}
