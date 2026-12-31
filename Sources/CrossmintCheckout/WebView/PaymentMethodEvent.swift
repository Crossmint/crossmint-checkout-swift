//
//  PaymentMethodEvent.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

enum PaymentMethodEvent: Equatable {
    case credentialsRequired
    case handshakeAnswered(id: String)
    case heightChanged(CGFloat)
    case stateChanged(CheckoutCardFormState)
    case submitAnswered(SubmitAnswer)

    enum Name: String {
        case credentialsRequired = "auth:required"
        case handshakeAnswered = "handshakeResponse"
        case heightChanged = "ui:height.changed"
        case stateChanged = "payment-method:change"
        case submitAnswered = "payment-method:result"
    }

    private struct HeightPayload: Decodable {
        let height: CGFloat
    }

    private struct ChangePayload: Decodable {
        let mode: String
        let empty: Bool
        let complete: Bool

        var state: CheckoutCardFormState {
            if mode == "existing" { return .savedCard }
            if complete { return .newCard(.complete) }
            return .newCard(empty ? .empty : .incomplete)
        }
    }

    init?(messageBody: Any) {
        guard
            let (name, message) = BridgeDecoding.eventName(of: messageBody),
            let event = Name(rawValue: name)
        else { return nil }

        switch event {
        case .credentialsRequired:
            self = .credentialsRequired
        case .handshakeAnswered:
            guard let handshake = BridgeDecoding.payload(HandshakePayload.self, from: message, event: name) else { return nil }
            self = .handshakeAnswered(id: handshake.requestVerificationId)
        case .heightChanged:
            guard let height = BridgeDecoding.payload(HeightPayload.self, from: message, event: name)?.height,
                  height > 0
            else { return nil }
            self = .heightChanged(height)
        case .stateChanged:
            guard let change = BridgeDecoding.payload(ChangePayload.self, from: message, event: name) else { return nil }
            self = .stateChanged(change.state)
        case .submitAnswered:
            guard let answer = BridgeDecoding.payload(SubmitAnswer.self, from: message, event: name) else { return nil }
            self = .submitAnswered(answer)
        }
    }
}
