//
//  CheckoutCard.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

/// A saved card.
public struct CheckoutCard: Sendable, Hashable, Identifiable {
    /// The identifier of the payment method. Your server uses it to pay with the card.
    public let id: String
    /// The brand of the card.
    public let brand: CheckoutCardBrand
    /// The last four digits of the card number.
    public let last4: String
    /// The expiration date of the card.
    public let expiration: Expiration
    /// The name of the cardholder. The value is `nil` when the buyer gave no name.
    public let cardholderName: String?
    /// The billing address. The value is `nil` when the card has no address.
    public let billingAddress: CheckoutBillingAddress?
    /// The address of an image of the card.
    public let imageURL: URL?
    /// A Boolean value that shows whether the card is the default card of the buyer.
    public let isDefault: Bool

    /// The expiration date of a card.
    public struct Expiration: Sendable, Hashable {
        /// The month, from 1 to 12.
        public let month: Int
        /// The year, with four digits.
        public let year: Int
    }
}
