//
//  SubmitAnswer.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

struct SubmitAnswer: Decodable, Equatable {
    let requestId: String
    let outcome: Result<CheckoutCard, CheckoutCardSubmitError>

    private enum CodingKeys: String, CodingKey {
        case requestId, result
    }

    private enum ResultKeys: String, CodingKey {
        case status, code, message, paymentMethod
    }

    private static let unreadableMessage = "The card form gave an unexpected answer. Try again."

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        requestId = try container.decode(String.self, forKey: .requestId)
        do {
            outcome = try Self.outcome(in: container.nestedContainer(keyedBy: ResultKeys.self, forKey: .result))
        } catch {
            Logger.checkout.error(LogEvents.bridgeInboundDecodeError, attributes: [
                "event": PaymentMethodEvent.Name.submitAnswered.rawValue,
                "error": "\(error)"
            ])
            outcome = .failure(.failed(message: Self.unreadableMessage))
        }
    }

    private static func outcome(
        in result: KeyedDecodingContainer<ResultKeys>
    ) throws -> Result<CheckoutCard, CheckoutCardSubmitError> {
        let message = try result.decodeIfPresent(String.self, forKey: .message) ?? unreadableMessage
        switch try result.decode(String.self, forKey: .status) {
        case "selected", "saved":
            return .success(try result.decode(CardPayload.self, forKey: .paymentMethod).card)
        case "invalid":
            return .failure(.invalid(field(for: try result.decodeIfPresent(String.self, forKey: .code)), message: message))
        case "unavailable":
            return .failure(.notReady)
        default:
            return .failure(.failed(message: message))
        }
    }

    private static func field(for code: String?) -> CheckoutCardSubmitError.Field {
        switch code {
        case "incomplete_card": .card
        case "invalid_billing_address": .billingAddress
        default: .unknown
        }
    }
}
