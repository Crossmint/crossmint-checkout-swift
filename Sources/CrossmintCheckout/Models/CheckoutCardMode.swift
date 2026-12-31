//
//  CheckoutCardMode.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

/// The cards that the buyer can submit.
public enum CheckoutCardMode: Sendable, Equatable {
    /// The buyer can only add a new card.
    case newCard
    /// The buyer can select a saved card or add a new card.
    ///
    /// A buyer with no saved cards sees only the fields of a new card.
    case savedOrNewCard
}
