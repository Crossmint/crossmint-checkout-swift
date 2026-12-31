//
//  HostedRequest.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation

@MainActor
final class HostedRequest<Success: Sendable, Failure: Error> {
    private struct Pending {
        let id: String
        let timeout: Task<Void, Never>
        var waiters: [CheckedContinuation<Result<Success, Failure>, Never>]
    }

    private var pending: Pending?
    private let waitForTimeout: @Sendable () async throws -> Void

    var id: String? { pending?.id }

    init(waitForTimeout: @escaping @Sendable () async throws -> Void) {
        self.waitForTimeout = waitForTimeout
    }

    func outcome(
        start: (_ id: String) -> Void,
        onTimeout: @escaping @MainActor (_ id: String) -> Void
    ) async -> Result<Success, Failure> {
        await withCheckedContinuation { waiter in
            guard pending == nil else {
                pending?.waiters.append(waiter)
                return
            }
            let id = UUID().uuidString
            let timeout = Task { [waitForTimeout] in
                guard (try? await waitForTimeout()) != nil else { return }
                onTimeout(id)
            }
            pending = Pending(id: id, timeout: timeout, waiters: [waiter])
            start(id)
        }
    }

    func finish(_ id: String, with outcome: Result<Success, Failure>) -> Bool {
        guard let request = pending, request.id == id else { return false }
        request.timeout.cancel()
        pending = nil
        request.waiters.forEach { $0.resume(returning: outcome) }
        return true
    }
}
