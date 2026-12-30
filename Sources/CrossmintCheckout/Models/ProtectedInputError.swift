//
//  ProtectedInputError.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

/// The reason why a protected field returned no identifier.
///
/// `localizedDescription` gives a text that you can show to the buyer.
public enum ProtectedInputError: Error, LocalizedError, Sendable, Equatable {
    /// The value is missing or is not valid. The buyer must correct it.
    case invalid
    /// The field is not ready, did not answer in 30 seconds, or could not store the value.
    case unavailable
    /// The field reloaded or went away during the call. Ignore this error.
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalid: "Check this field and try again."
        case .unavailable: "Something went wrong with this field. Try again."
        case .cancelled: "The field closed before it finished."
        }
    }
}
