//
//  CvcRecollectionEvent.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

enum CvcRecollectionEvent: Equatable {
    case credentialsRequired
    case heightChanged(CGFloat)
    case completed
    case failed(CvcRecollectionError)

    enum Name: String {
        case credentialsRequired = "auth:required"
        case heightChanged = "ui:height.changed"
        case completed = "cvc:complete"
        case failed = "cvc:error"
    }

    private struct ErrorPayload: Decodable {
        let retriable: Bool?
        let reason: String?
        let message: String?
    }

    init?(messageBody: Any) {
        guard
            let (name, message) = BridgeDecoding.eventName(of: messageBody),
            let event = Name(rawValue: name)
        else { return nil }

        switch event {
        case .credentialsRequired:
            self = .credentialsRequired
        case .heightChanged:
            guard let payload = BridgeDecoding.payload(HeightPayload.self, from: message, event: name),
                  payload.isUsable
            else { return nil }
            self = .heightChanged(payload.height)
        case .completed:
            self = .completed
        case .failed:
            let payload = BridgeDecoding.payload(ErrorPayload.self, from: message, event: name)
            self = .failed(CvcRecollectionError(
                retriable: payload?.retriable ?? false,
                reason: CvcRecollectionError.Reason(rawValue: payload?.reason ?? "") ?? .unknown,
                message: payload?.message ?? ""
            ))
        }
    }
}
