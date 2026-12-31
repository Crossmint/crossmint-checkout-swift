//
//  LogSurface.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 9/14/26.
//

import Foundation

enum LogSurface: String {
    case embeddedCheckout = "embedded-checkout"
    case identityVerification = "identity-verification"
    case embeddedOfframp = "embedded-offramp"
    case paymentMethodManagement = "payment-method-management"
    case cvcRecollection = "cvc-recollection"
    case protectedInput = "protected-input"
}
