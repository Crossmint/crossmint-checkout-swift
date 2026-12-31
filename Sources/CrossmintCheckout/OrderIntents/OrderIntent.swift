//
//  OrderIntent.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

enum CardRail: CaseIterable, Hashable, Sendable {
    case visa
    case mastercard
    case encryptedCard
}

struct OrderIntent: Equatable, Sendable {
    enum RailStatus: String, Sendable {
        case active
        case waitingForVerification = "pending_verification"
        case waitingForCvc = "pending_cvc_recollection"
        case failed = "error"
    }

    enum NextStep: Equatable, Sendable {
        case authorized(CardRail)
        case checkWithNetwork(CardRail, CardNetworkTicket)
        case recollectCvc
        case expired
        case unusable
    }

    let id: String
    let isOpen: Bool
    let expiresAt: Date
    let rails: [CardRail: RailStatus]
    let ticket: CardNetworkTicket?

    func nextStep(checking networks: Set<CardRail>, at now: Date) -> NextStep {
        guard isOpen, now < expiresAt else { return .expired }
        if let rail = CardRail.allCases.first(where: { rails[$0] == .active }) {
            return .authorized(rail)
        }
        if let ticket, let network = CardRail.allCases.first(where: {
            networks.contains($0) && rails[$0] == .waitingForVerification
        }) {
            return .checkWithNetwork(network, ticket)
        }
        return rails[.encryptedCard] == .waitingForCvc ? .recollectCvc : .unusable
    }
}

extension OrderIntent: Decodable {
    private enum CodingKeys: CodingKey {
        case orderIntentId, status, expiresAt, rails, verificationConfig
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .orderIntentId)
        isOpen = try container.decode(String.self, forKey: .status) == "active"
        guard let expiry = Self.date(fromISO8601: try container.decode(String.self, forKey: .expiresAt)) else {
            throw DecodingError.dataCorruptedError(
                forKey: .expiresAt, in: container, debugDescription: "Expected an ISO 8601 date"
            )
        }
        expiresAt = expiry
        rails = Self.cardRails(in: try container.decode([RailPayload].self, forKey: .rails))
        do {
            ticket = try container.decodeIfPresent(CardNetworkTicket.self, forKey: .verificationConfig)
        } catch {
            Logger.checkout.warning(LogEvents.orderIntentTicketDropped)
            ticket = nil
        }
    }

    private static func date(fromISO8601 text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions.insert(.withFractionalSeconds)
        return formatter.date(from: text)
    }

    private static func cardRails(in payloads: [RailPayload]) -> [CardRail: RailStatus] {
        var rails: [CardRail: RailStatus] = [:]
        for payload in payloads where payload.credentialFormats?.contains("card") != false {
            guard payload.credentialFormats != nil,
                  let rail = payload.cardRail,
                  let status = payload.status.flatMap(RailStatus.init)
            else {
                Logger.checkout.warning(LogEvents.orderIntentRailDropped, attributes: payload.identity)
                continue
            }
            rails[rail] = status
        }
        return rails
    }
}

struct CardRegistration: Decodable, Equatable, Sendable {
    let isPending: Bool

    private enum CodingKeys: CodingKey {
        case rails
    }

    init(from decoder: Decoder) throws {
        let rails = try decoder.container(keyedBy: CodingKeys.self).decode([RailPayload].self, forKey: .rails)
        isPending = rails.contains { $0.cardRail != nil && $0.status == "pending" }
    }
}

struct CardNetworkTicket: Equatable, Sendable {
    let allowanceId: String
    let publicApiKey: String
    let isProduction: Bool
}

extension CardNetworkTicket: Decodable {
    private enum CodingKeys: CodingKey {
        case allowanceId, publicApiKey, environment
    }

    private enum Environment: String, Decodable {
        case production, test
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        allowanceId = try container.decode(String.self, forKey: .allowanceId)
        publicApiKey = try container.decode(String.self, forKey: .publicApiKey)
        isProduction = try container.decode(Environment.self, forKey: .environment) == .production
    }
}

extension CardNetworkTicket: CustomDebugStringConvertible, CustomReflectable {
    var debugDescription: String { "CardNetworkTicket(redacted)" }
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

private struct RailPayload: Decodable {
    let rail: String?
    let provider: String?
    let status: String?
    let credentialFormats: [String]?

    private enum CodingKeys: CodingKey {
        case rail, provider, status, credentialFormats
    }

    init(from decoder: Decoder) {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        rail = try? container?.decode(String.self, forKey: .rail)
        provider = try? container?.decode(String.self, forKey: .provider)
        status = try? container?.decode(String.self, forKey: .status)
        credentialFormats = try? container?.decode([String].self, forKey: .credentialFormats)
    }

    var cardRail: CardRail? {
        switch (rail, provider) {
        case ("agentic-token", "vic"): .visa
        case ("agentic-token", "agentpay"): .mastercard
        case ("encrypted-card", _): .encryptedCard
        default: nil
        }
    }

    var identity: [String: String] {
        ["rail": rail, "provider": provider, "railStatus": status].compactMapValues { $0 }
    }
}
