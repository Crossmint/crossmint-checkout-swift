//
//  CardNetworkCheck.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

enum CardNetworkCheckError: Error, Equatable {
    case unsupported
    case notApproved
    case couldNotOpenPage
    case failed(HTTPFailure)
    case cancelled
}

struct CardNetworkCheck: Sendable {
    enum State: Equatable {
        case waitingForBuyer
        case approved
        case closedEarly
        case finished(CardNetworkCheckError?)

        func after(_ event: Event) -> State {
            switch (self, event) {
            case (.waitingForBuyer, .approved): .approved
            case (.waitingForBuyer, .pageClosed): .closedEarly
            case (.approved, .pageClosed), (.closedEarly, .approved): .finished(nil)
            case (.closedEarly, .graceEnded): .finished(.notApproved)
            case (.waitingForBuyer, .failed(let error)), (.closedEarly, .failed(let error)): .finished(error)
            case (.waitingForBuyer, .graceEnded), (.closedEarly, .pageClosed), (.approved, _), (.finished, _): self
            }
        }
    }

    enum Event: Equatable, Sendable {
        case approved
        case pageClosed
        case graceEnded
        case failed(CardNetworkCheckError)
    }

    private static let network = "mastercard"
    private static let pollInterval: TimeInterval = 2
    private static let defaultTimeLimit: TimeInterval = 300
    private static let graceAfterClose: TimeInterval = 10
    private static let retryLimit = 3

    let ticket: CardNetworkTicket
    let http: HTTPClient
    let openPage: @MainActor @Sendable (URL) async throws(CardNetworkCheckError) -> Void
    var now: @Sendable () -> Date = { Date() }
    var sleep: @Sendable (TimeInterval) async throws -> Void = {
        try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000))
    }

    func run(agentName: String, locale: CheckoutLocale?) async throws(CardNetworkCheckError) {
        Logger.checkout.info(LogEvents.cardNetworkCheckStart, attributes: ["network": Self.network])
        do {
            try await check(agentName: agentName, locale: locale)
        } catch {
            logOutcome(error.outcome)
            throw error
        }
        logOutcome("approved")
    }

    private func logOutcome(_ outcome: String) {
        Logger.checkout.info(LogEvents.cardNetworkCheckFinished, attributes: [
            "network": Self.network, "outcome": outcome
        ])
    }

    private func check(agentName: String, locale: CheckoutLocale?) async throws(CardNetworkCheckError) {
        let device = Action.DeviceContext(
            languageCode: locale?.rawValue ?? Locale.preferredLanguages.first,
            timeZone: TimeZone.current.identifier
        )
        let start = Action(action: "start", displayName: agentName, deviceContext: device)
        switch try await send(start, retries: Self.retryLimit) {
        case .active:
            return
        case .pending:
            throw .unsupported
        case .openPage(let page, let expiresAt):
            let openedAt = now()
            let expiry = expiresAt.flatMap { $0 > openedAt ? $0 : nil }
            try await follow(page, until: expiry ?? openedAt.addingTimeInterval(Self.defaultTimeLimit))
        }
    }

    private func follow(_ page: URL, until deadline: Date) async throws(CardNetworkCheckError) {
        let error: CardNetworkCheckError? = await withTaskGroup(of: Event.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                do throws(CardNetworkCheckError) {
                    try await openPage(page)
                    return .pageClosed
                } catch {
                    return .failed(error)
                }
            }
            group.addTask { await pollForApproval(until: deadline) }
            var state = State.waitingForBuyer
            while let event = await group.next() {
                if Task.isCancelled { return .cancelled }
                state = state.after(event)
                if case .finished(let error) = state { return error }
                if state == .closedEarly {
                    group.addTask {
                        try? await sleep(Self.graceAfterClose)
                        return .graceEnded
                    }
                }
            }
            return nil
        }
        if let error { throw error }
    }

    private func pollForApproval(until deadline: Date) async -> Event {
        while true {
            let isLast = now() >= deadline
            do throws(CardNetworkCheckError) {
                switch try await send(Action(action: "complete"), retries: isLast ? Self.retryLimit : 0) {
                case .active: return .approved
                case .openPage: return .failed(.notApproved)
                case .pending where isLast: return .failed(.notApproved)
                case .pending: break
                }
            } catch {
                guard case .failed = error, !isLast else { return .failed(error) }
            }
            do { try await sleep(Self.pollInterval) } catch { return .failed(.cancelled) }
        }
    }

    private func send(_ action: Action, retries: Int) async throws(CardNetworkCheckError) -> Answer {
        var retries = retries
        while true {
            do {
                return try await http.send(request(for: action))
            } catch let failure as HTTPFailure {
                Logger.checkout.warning(LogEvents.cardNetworkCheckRequestFailed, attributes: [
                    "network": Self.network, "status": failure.status.map(String.init), "code": failure.code
                ].compactMapValues { $0 })
                let error = CardNetworkCheckError(failure)
                guard case .failed = error, retries > 0 else { throw error }
            } catch {
                throw error is CancellationError ? .cancelled : .unsupported
            }
            retries -= 1
            do { try await sleep(Self.pollInterval) } catch { throw .cancelled }
        }
    }

    private func request(for action: Action) throws -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = ticket.isProduction ? "api.basistheory.com" : "api.test.basistheory.com"
        components.path = "/agentic/allowances/\(ticket.allowanceId)/verify"
        guard let url = components.url else { throw CardNetworkCheckError.unsupported }
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(ticket.publicApiKey, forHTTPHeaderField: "BT-API-KEY")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(action)
        return request
    }
}

private extension CardNetworkCheckError {
    init(_ failure: HTTPFailure) {
        switch (failure.status, failure.code) {
        case _ where failure.isTransient, (409, _), (429, _): self = .failed(failure)
        case (422, "PROVIDER_VERIFICATION_FAILED"), (400, "VERIFICATION_STATE_INVALID"): self = .notApproved
        default: self = .unsupported
        }
    }

    var outcome: String {
        switch self {
        case .unsupported: "unsupported"
        case .notApproved: "notApproved"
        case .couldNotOpenPage: "couldNotOpenPage"
        case .failed: "failed"
        case .cancelled: "cancelled"
        }
    }
}

private struct Action: Encodable {
    struct DeviceContext: Encodable {
        let languageCode: String?
        let timeZone: String
    }

    let rail = "agentic-token"
    let provider = "agentpay"
    let action: String
    var displayName: String?
    var deviceContext: DeviceContext?
}

private enum Answer: Decodable {
    case active
    case pending
    case openPage(URL, expiresAt: Date?)

    private enum CodingKeys: String, CodingKey {
        case status
        case nextAction = "next_action"
    }

    private enum Status: String, Decodable {
        case active
        case verificationRequired = "verification_required"
    }

    private struct Redirect: Decodable {
        enum Kind: String, Decodable {
            case redirect
        }

        enum CodingKeys: String, CodingKey {
            case type, uri
            case expiresAt = "expires_at"
        }

        let type: Kind
        let uri: URL
        let expiresAt: String?
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard try container.decode(Status.self, forKey: .status) == .verificationRequired else {
            self = .active
            return
        }
        guard let redirect = try container.decodeIfPresent(Redirect.self, forKey: .nextAction) else {
            self = .pending
            return
        }
        self = .openPage(redirect.uri, expiresAt: redirect.expiresAt.flatMap(OrderIntent.date))
    }
}
