//
//  CheckoutBillingAddressCollection.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

/// The source of the billing address of a new card.
///
/// Card issuers decline more cards that have no billing address.
public enum CheckoutBillingAddressCollection: Sendable {
    /// The form collects the address. The address is required.
    ///
    /// - Parameters:
    ///   - prefill: The values that the fields start with. A change reloads the form.
    ///   - line2: The treatment of the second address line.
    case collected(prefill: CheckoutBillingAddressPrefill? = nil, line2: Line2 = .optional)
    /// Your app supplies the address, and the form shows no address fields.
    ///
    /// The SDK calls the closure at each submit. If the closure returns `nil`, the submit of a new card throws
    /// ``CheckoutCardSubmitError/invalid(_:message:)``. A saved card ignores the address.
    case supplied(@MainActor () -> CheckoutBillingAddress?)
    /// A new card has no billing address.
    case omitted

    /// The treatment of the second address line.
    public enum Line2: String, Sendable {
        /// The form shows the line. The buyer can leave it empty.
        case optional
        /// The form shows the line. The buyer must fill it.
        case required
        /// The form does not show the line.
        case hidden
    }
}
