//
//  CheckoutCardBrand.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

/// The brand of a card.
public enum CheckoutCardBrand: String, Sendable, Hashable {
    case visa
    case mastercard
    case amex
    case discover
    case dinersClub = "diners-club"
    case jcb
    case unionPay = "unionpay"
    /// A brand this SDK version does not know.
    case unknown
}
