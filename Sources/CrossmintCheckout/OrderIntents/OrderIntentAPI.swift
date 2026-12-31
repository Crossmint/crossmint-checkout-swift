//
//  OrderIntentAPI.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

struct OrderIntentAPI: Sendable {
    let environment: CheckoutEnvironment
    let apiKey: String
    let bundleId: String
    let http: HTTPClient

    func register(cardId: String, jwt: String) async throws -> CardRegistration {
        let path = ["payment-methods", cardId, "order-intent-registration"]
        return try await http.send(request("PUT", path, body: "{}", jwt: jwt))
    }

    func create(_ order: OrderIntentRequest, jwt: String) async throws -> OrderIntent {
        try await http.send(request("POST", ["order-intents"], body: order.toJSON(), jwt: jwt))
    }

    func orderIntent(_ id: String, jwt: String) async throws -> OrderIntent {
        try await http.send(request("GET", ["order-intents", id], jwt: jwt))
    }

    private func request(
        _ method: String,
        _ path: [String],
        body: String? = nil,
        jwt: String
    ) throws -> URLRequest {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        let encodedPath = path.map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0 }.joined(separator: "/")
        guard let url = URL(string: "https://\(environment.crossmintHost)/api/unstable/\(encodedPath)") else {
            throw CheckoutError.invalidConfiguration("Failed to construct URL")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("Bearer \(jwt)", forHTTPHeaderField: "Authorization")
        request.setValue(bundleId, forHTTPHeaderField: "x-app-identifier")
        request.setValue(SDKVersion.name, forHTTPHeaderField: "x-client-name")
        request.setValue(SDKVersion.version, forHTTPHeaderField: "x-client-version")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(body.utf8)
        }
        return request
    }
}
