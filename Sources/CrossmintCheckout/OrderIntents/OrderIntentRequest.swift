//
//  OrderIntentRequest.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

struct OrderIntentRequest: Sendable {
    struct Merchant: Encodable, Sendable {
        let name: String
        let url: URL
        let countryCode: String
        let categoryCode: String?
    }

    let cardId: String
    let amount: Decimal
    let currency: String
    let merchant: Merchant
    let description: String
    let expiresAt: Date
}

extension OrderIntentRequest: Encodable {
    private enum CodingKeys: CodingKey {
        case paymentMethodId, amount, merchant, description, expiresAt
    }

    private enum AmountKeys: CodingKey {
        case value, currency
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(cardId, forKey: .paymentMethodId)
        try container.encode(merchant, forKey: .merchant)
        try container.encode(description, forKey: .description)
        try container.encode(ISO8601DateFormatter().string(from: expiresAt), forKey: .expiresAt)
        var amountContainer = container.nestedContainer(keyedBy: AmountKeys.self, forKey: .amount)
        try amountContainer.encode(Self.decimalString(amount), forKey: .value)
        try amountContainer.encode(currency, forKey: .currency)
    }

    private static func decimalString(_ amount: Decimal) -> String {
        var amount = amount
        var rounded = Decimal()
        NSDecimalRound(&rounded, &amount, 4, .plain)
        return rounded.description
    }
}
