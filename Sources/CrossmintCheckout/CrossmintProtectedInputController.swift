//
//  CrossmintProtectedInputController.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation
import Combine

/// The state and the collect action of one protected field.
///
/// Give an instance to ``CrossmintProtectedInput``. Call ``collect(expiresAt:)`` from your own button. Use one
/// controller for each field.
@MainActor
public final class CrossmintProtectedInputController: ObservableObject {
    struct FieldState: Encodable, Equatable {
        var disabled = false
        var invalid = false
    }

    private struct CollectRequest: Encodable {
        let requestId: String
        var jwt: String
        let apiKey: String
        let expiresAt: String?
    }

    /// A Boolean value that shows whether the field can collect a value.
    public var isReady: Bool { page != nil }

    @Published private var page: BridgeResponder?
    private var apiKey = ""
    private var jwt = ""
    private var fieldState = FieldState()
    private var sent: CollectRequest?
    private let request: HostedRequest<String, ProtectedInputError>
    private let waitForRetry: @Sendable () async throws -> Void

    /// Creates a controller.
    public convenience init() {
        self.init(
            waitForTimeout: { try await Task.sleep(nanoseconds: 30_000_000_000) },
            waitForRetry: { try await Task.sleep(nanoseconds: 500_000_000) }
        )
    }

    init(
        waitForTimeout: @escaping @Sendable () async throws -> Void,
        waitForRetry: @escaping @Sendable () async throws -> Void
    ) {
        request = HostedRequest(waitForTimeout: waitForTimeout)
        self.waitForRetry = waitForRetry
    }

    /// Stores the value at Crossmint, and returns its identifier.
    ///
    /// Send the identifier in the answer to the agent checkout.
    ///
    /// A call during a different call waits for that call and gets the same result. If you cancel the task that calls
    /// this method, the call continues.
    ///
    /// - Parameter expiresAt: The time when the stored value expires. The maximum is 7 days from now. A `nil` value
    ///   keeps it for 24 hours.
    public func collect(expiresAt: Date? = nil) async throws(ProtectedInputError) -> String {
        guard let page else { throw .unavailable }
        let outcome = await request.outcome { id in
            let collect = CollectRequest(
                requestId: id, jwt: jwt, apiKey: apiKey, expiresAt: expiresAt?.ISO8601Format()
            )
            sent = collect
            send(collect, to: page)
        } onTimeout: { [weak self] id in
            self?.finish(id, with: .failure(.unavailable))
        }
        return try outcome.get()
    }

    func collectAgain(_ requestId: String) {
        Task {
            try? await waitForRetry()
            guard let page, var sent, request.id == requestId else { return }
            sent.jwt = jwt
            send(sent, to: page)
        }
    }

    private func send(_ collect: CollectRequest, to page: BridgeResponder) {
        Task {
            guard await !page.post("protected-input:collect", collect) else { return }
            finish(collect.requestId, with: .failure(.unavailable))
        }
    }

    func update(apiKey: String, jwt: String, fieldState: FieldState) {
        self.apiKey = apiKey
        self.jwt = jwt
        guard fieldState != self.fieldState else { return }
        self.fieldState = fieldState
        postFieldState()
    }

    private func postFieldState() {
        guard let page else { return }
        Task { await page.post("protected-input:state", fieldState) }
    }

    func connect(to page: BridgeResponder) {
        finishPending(with: .cancelled)
        self.page = page
        Logger.checkout.info(LogEvents.protectedInputReady)
        postFieldState()
    }

    func disconnect(from page: BridgeResponder) {
        guard self.page === page else { return }
        self.page = nil
        finishPending(with: .cancelled)
    }

    func fail() {
        page = nil
        finishPending(with: .unavailable)
    }

    func finish(_ requestId: String, with outcome: Result<String, ProtectedInputError>) {
        guard request.finish(requestId, with: outcome) else {
            return Logger.checkout.warning(LogEvents.protectedInputCollectLate, attributes: ["outcome": outcome.logName])
        }
        Logger.checkout.info(LogEvents.protectedInputCollectFinished, attributes: ["outcome": outcome.logName])
    }

    private func finishPending(with error: ProtectedInputError) {
        guard let id = request.id else { return }
        finish(id, with: .failure(error))
    }
}

private extension Result<String, ProtectedInputError> {
    var logName: String {
        switch self {
        case .success: "collected"
        case .failure(.invalid): "invalid"
        case .failure(.unavailable): "unavailable"
        case .failure(.cancelled): "cancelled"
        }
    }
}
