//
//  ProtectedInputEvent.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

enum ProtectedInputEvent: Equatable {
    case heightChanged(CGFloat)
    case fieldLoading(requestId: String)
    case answered(requestId: String, Result<String, ProtectedInputError>)

    enum Name: String {
        case heightChanged = "ui:height.changed"
        case answered = "protected-input:result"
    }

    private struct Answer: Decodable {
        struct Details: Decodable {
            let status: String?
            let code: String?
            let input: Input?
        }

        struct Input: Decodable {
            let protectedInputId: String
        }

        let requestId: String
        let result: Details
    }

    init?(messageBody: Any) {
        guard
            let (name, message) = BridgeDecoding.eventName(of: messageBody),
            let event = Name(rawValue: name)
        else { return nil }

        switch event {
        case .heightChanged:
            guard let payload = BridgeDecoding.payload(HeightPayload.self, from: message, event: name),
                  payload.isUsable
            else { return nil }
            self = .heightChanged(payload.height)
        case .answered:
            guard let answer = BridgeDecoding.payload(Answer.self, from: message, event: name) else { return nil }
            switch (answer.result.status, answer.result.input) {
            case ("collected", let input?):
                self = .answered(requestId: answer.requestId, .success(input.protectedInputId))
            case ("invalid", _):
                self = .answered(requestId: answer.requestId, .failure(.invalid))
            case ("superseded", _):
                self = .answered(requestId: answer.requestId, .failure(.cancelled))
            case ("unavailable", _) where answer.result.code == "collector_unavailable":
                self = .fieldLoading(requestId: answer.requestId)
            default:
                self = .answered(requestId: answer.requestId, .failure(.unavailable))
            }
        }
    }
}
