//
//  CheckoutCardFormState.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

/// The state of the card form.
public enum CheckoutCardFormState: Sendable, Equatable {
    /// The form is not ready.
    case loading
    /// The form shows the fields of a new card.
    case newCard(Entry)
    /// The buyer selected a saved card.
    case savedCard
    /// The form did not load.
    ///
    /// The message is for developers. To load the form again, keep the view on screen and give it a new `id(_:)`.
    /// A new attempt can work only when `retriable` is `true`.
    case unavailable(retriable: Bool, message: String)

    /// The progress of the buyer in the fields of a new card.
    public enum Entry: Sendable, Equatable {
        /// The buyer entered nothing. Prefilled values do not count.
        case empty
        /// A required value is missing or is not valid.
        case incomplete
        /// The card is ready to save.
        case complete
    }
}
