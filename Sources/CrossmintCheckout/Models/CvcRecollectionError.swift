//
//  CvcRecollectionError.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

/// An error from the security code form.
///
/// After ``Reason/providerError`` and ``Reason/verificationRefused``, the form stays on screen and the buyer can try
/// again. After any other error, the form can be gone. To load the form again, give the view a new `id(_:)`.
///
/// When `retriable` is `false`, correct the cause before you load the form again.
public struct CvcRecollectionError: Error, LocalizedError, Sendable, Equatable {
    /// The cause of the error.
    public enum Reason: String, Sendable, Equatable {
        /// The form did not load.
        case widgetUnavailable = "widget-unavailable"
        /// The API key, the card, or another setting is not valid.
        case invalidConfiguration = "invalid-configuration"
        /// Crossmint rejected the token of the buyer or the API key.
        case invalidCredentials = "invalid-credentials"
        /// Crossmint could not save the new security code.
        case providerError = "provider-error"
        /// Crossmint could not confirm the new security code.
        case verificationRefused = "verification-refused"
        /// A different cause, or a cause this SDK version does not know.
        case unknown
    }

    /// A Boolean value that shows whether a new attempt can work.
    public let retriable: Bool
    /// The cause of the error.
    public let reason: Reason
    /// The text that describes the error.
    ///
    /// The text is for developers, not for the buyer.
    public let message: String

    public var errorDescription: String? { message }
}

extension CvcRecollectionError {
    init(loadFailure message: String, statusCode: Int?) {
        let retriable = (statusCode ?? 500) >= 500
        self.init(retriable: retriable, reason: retriable ? .widgetUnavailable : .invalidConfiguration, message: message)
    }
}
