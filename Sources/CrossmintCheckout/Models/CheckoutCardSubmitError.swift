//
//  CheckoutCardSubmitError.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

/// The reason why a submit returned no card.
///
/// `localizedDescription` gives a text that you can show to the buyer.
public enum CheckoutCardSubmitError: Error, LocalizedError, Sendable, Equatable {
    /// The buyer must correct a value. The message is for the buyer.
    case invalid(Field, message: String)
    /// The form did not confirm the card.
    ///
    /// In rare cases, such as a lost connection, the card can be saved.
    /// The message can contain technical text. Log it, and show `localizedDescription` to the buyer.
    case failed(message: String)
    /// The form is not ready, or it did not load.
    case notReady
    /// The form did not answer in 60 seconds.
    ///
    /// The card can be saved. A new submit of the same form returns the saved card.
    case timedOut
    /// The view reloaded or went away during the submit. Ignore this error.
    ///
    /// The card can be saved.
    case cancelled

    /// The part of the form that the buyer must correct.
    public enum Field: Sendable, Equatable {
        /// The card fields.
        case card
        /// The billing address.
        case billingAddress
        /// A part this SDK version does not know.
        case unknown
    }

    public var errorDescription: String? {
        switch self {
        case .invalid(_, let message): message
        case .failed: "Something went wrong with the card. Try again."
        case .notReady: "The card form is not ready. Try again."
        case .timedOut: "The card form did not answer. Try again."
        case .cancelled: "The card form closed before it finished."
        }
    }
}
