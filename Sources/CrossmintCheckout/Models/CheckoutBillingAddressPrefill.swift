//
//  CheckoutBillingAddressPrefill.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

/// The values that the billing address fields start with.
///
/// The buyer can edit each value. The form ignores a value that is not valid and keeps the other values.
public struct CheckoutBillingAddressPrefill: Sendable, Hashable {
    let country: CheckoutCountry
    let line1: String?
    let line2: String?
    let city: String?
    let stateOrRegion: String?
    let postalCode: String?

    /// Creates the start values.
    ///
    /// - Parameters:
    ///   - country: The country that the form starts with.
    ///   - line1: The street and the number.
    ///   - line2: The second line, such as the apartment.
    ///   - city: The city.
    ///   - stateOrRegion: The ISO 3166-2 code without the country, such as `"FL"` for Florida.
    ///   - postalCode: The postal code.
    public init(
        country: CheckoutCountry,
        line1: String? = nil,
        line2: String? = nil,
        city: String? = nil,
        stateOrRegion: String? = nil,
        postalCode: String? = nil
    ) {
        self.country = country
        self.line1 = line1
        self.line2 = line2
        self.city = city
        self.stateOrRegion = stateOrRegion
        self.postalCode = postalCode
    }

    /// Creates the start values from a full address, such as the address of a saved card.
    public init(_ address: CheckoutBillingAddress) {
        self.init(
            country: address.country,
            line1: address.line1,
            line2: address.line2,
            city: address.city,
            stateOrRegion: address.stateOrRegion,
            postalCode: address.postalCode
        )
    }
}
