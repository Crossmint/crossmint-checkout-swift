//
//  PaymentMethodPayloads.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

struct BillingAddressPayload: Codable, Equatable {
    var country: String?
    var line1: String?
    var line2: String?
    var city: String?
    var stateOrRegion: String?
    var postalCode: String?
}

extension BillingAddressPayload {
    init(_ prefill: CheckoutBillingAddressPrefill) {
        self.init(
            country: prefill.country.rawValue,
            line1: prefill.line1,
            line2: prefill.line2,
            city: prefill.city,
            stateOrRegion: prefill.stateOrRegion,
            postalCode: prefill.postalCode
        )
    }

    var address: CheckoutBillingAddress? {
        guard let country = country.flatMap(CheckoutCountry.init(rawValue:)), let line1, let city else { return nil }
        return CheckoutBillingAddress(
            country: country,
            line1: line1,
            line2: line2.nonEmpty,
            city: city,
            stateOrRegion: stateOrRegion.nonEmpty,
            postalCode: postalCode.nonEmpty
        )
    }
}

struct BillingDetails<Address: Encodable>: Encodable {
    struct Wrapped: Encodable {
        let address: Address
    }

    let billingDetails: Wrapped

    init(address: Address) {
        billingDetails = Wrapped(address: address)
    }
}

enum AddressField: Encodable {
    case shown(line2: String)
    case hidden

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .shown(let line2): try container.encode(["line2": line2])
        case .hidden: try container.encode(false)
        }
    }
}

struct SubmitRequest: Encodable {
    let requestId: String
    let billingDetails: BillingDetails<BillingAddressPayload>.Wrapped?
}

struct AuthPayload: Encodable {
    let jwt: String
}

struct HandshakePayload: Codable {
    let requestVerificationId: String
}

struct HeightPayload: Decodable {
    let height: CGFloat

    var isUsable: Bool { height > 0 && height <= 10_000 }
}

struct CardPayload: Decodable {
    private struct Details: Decodable {
        let brand: String
        let last4: String
        let expiration: Expiration
        let billing: Billing?
    }

    private struct Expiration: Decodable {
        let month: String
        let year: String
    }

    private struct Billing: Decodable {
        let name: String?
        let address: BillingAddressPayload?
    }

    private struct Display: Decodable {
        let imageUrl: String?
    }

    private enum CodingKeys: String, CodingKey {
        case paymentMethodId, card, display
        case isDefault = "default"
    }

    let card: CheckoutCard

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let details = try container.decode(Details.self, forKey: .card)
        guard let month = Int(details.expiration.month), let year = Int(details.expiration.year) else {
            throw DecodingError.dataCorruptedError(forKey: .card, in: container, debugDescription: "The expiration is not a date")
        }
        let display = try container.decodeIfPresent(Display.self, forKey: .display)
        card = CheckoutCard(
            id: try container.decode(String.self, forKey: .paymentMethodId),
            brand: CheckoutCardBrand(rawValue: details.brand) ?? .unknown,
            last4: details.last4,
            expiration: CheckoutCard.Expiration(month: month, year: year),
            cardholderName: (details.billing?.name).nonEmpty,
            billingAddress: details.billing?.address?.address,
            imageURL: display?.imageUrl.flatMap(URL.init(string:)),
            isDefault: try container.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
        )
    }
}

private extension String? {
    var nonEmpty: String? {
        flatMap { $0.isEmpty ? nil : $0 }
    }
}
