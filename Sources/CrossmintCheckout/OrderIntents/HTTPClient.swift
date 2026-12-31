//
//  HTTPClient.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

struct HTTPClient: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    let transport: Transport

    static let live: HTTPClient = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        let session = URLSession(configuration: configuration)
        return HTTPClient { request in
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }
            return (data, response)
        }
    }()

    func send<Response: Decodable>(_ request: URLRequest) async throws -> Response {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport(request)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw HTTPFailure(transportError: error)
        }
        guard 200..<300 ~= response.statusCode else {
            throw HTTPFailure(status: response.statusCode, body: data)
        }
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            Logger.checkout.error(LogEvents.apiResponseDecodeError, attributes: ["error": "\(error)"])
            throw HTTPFailure(status: response.statusCode, code: nil, message: "Unexpected response")
        }
    }
}

struct HTTPFailure: Error, Equatable {
    let status: Int?
    let code: String?
    let message: String

    var isTransient: Bool {
        status.map { $0 >= 500 } ?? true
    }
}

extension HTTPFailure {
    private struct Body: Decodable {
        let code: String?
        let message: String?

        private enum CodingKeys: CodingKey {
            case code, type, message
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            code = (try? container.decode(String.self, forKey: .code))
                ?? (try? container.decode(String.self, forKey: .type))
            message = (try? container.decode(String.self, forKey: .message))
                ?? (try? container.decode([String].self, forKey: .message))?.joined(separator: "; ")
        }
    }

    init(status: Int, body: Data) {
        let body = try? JSONDecoder().decode(Body.self, from: body)
        self.init(status: status, code: body?.code, message: body?.message ?? "HTTP \(status)")
    }

    init(transportError error: Error) {
        let error = error as NSError
        self.init(status: nil, code: nil, message: "The request failed (\(error.domain) \(error.code))")
    }
}
