//
//  ProtectedInputField.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

/// A field of an agent checkout with a value that your app must not read, for example a password.
///
/// Decode it from a field of the agent checkout response that has the `protected` handling. A field with a different
/// handling does not decode.
public struct ProtectedInputField: Decodable, Sendable, Hashable, Identifiable {
    private struct Descriptor: Codable {
        let key: String
        let label: String
        let required: Bool
        let handling: Handling
        let input: AnyCodable
    }

    private enum Handling: String, Codable {
        case protected
    }

    /// The key of the field in the answer to the agent checkout.
    public let key: String
    /// The name of the field, for the buyer.
    public let label: String
    /// A Boolean value that shows whether the buyer must enter a value.
    public let isRequired: Bool
    let json: String

    public var id: String { key }

    public init(from decoder: Decoder) throws {
        let descriptor = try Descriptor(from: decoder)
        key = descriptor.key
        label = descriptor.label
        isRequired = descriptor.required
        json = try descriptor.toJSON()
    }
}
