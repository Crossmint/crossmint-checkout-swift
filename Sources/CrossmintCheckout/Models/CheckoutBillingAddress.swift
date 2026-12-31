//
//  CheckoutBillingAddress.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

/// The billing address of a card.
public struct CheckoutBillingAddress: Sendable, Hashable {
    /// The country of the address.
    public let country: CheckoutCountry
    /// The street and the number.
    public let line1: String
    /// The second line, such as the apartment.
    public let line2: String?
    /// The city.
    public let city: String
    /// The state or the region.
    ///
    /// For the United States and Canada, the value is the code of the state or the province, such as `"FL"`.
    public let stateOrRegion: String?
    /// The postal code.
    public let postalCode: String?

    /// Creates a billing address.
    ///
    /// Set `stateOrRegion` or `postalCode` to `nil` only when the country does not use it.
    public init(
        country: CheckoutCountry,
        line1: String,
        line2: String? = nil,
        city: String,
        stateOrRegion: String?,
        postalCode: String?
    ) {
        self.country = country
        self.line1 = line1
        self.line2 = line2
        self.city = city
        self.stateOrRegion = stateOrRegion
        self.postalCode = postalCode
    }
}
