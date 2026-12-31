//
//  CrossmintPaymentMethodManagementController.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation
import Combine

/// The state and the submit action of one card form.
///
/// Give an instance to ``CrossmintPaymentMethodManagement``. Call ``submit()`` from your own button, and use
/// ``canSubmit`` to enable the button. Use one controller for each view.
@MainActor
public final class CrossmintPaymentMethodManagementController: ObservableObject {
    /// The state of the form.
    @Published public private(set) var state: CheckoutCardFormState = .loading
    /// A Boolean value that shows whether a submit is in progress.
    @Published public private(set) var isSubmitting = false

    /// A Boolean value that shows whether the form has a card to submit and no submit is in progress.
    public var canSubmit: Bool {
        !isSubmitting && (state == .savedCard || state == .newCard(.complete))
    }

    private struct PendingSubmit {
        let requestId: String
        let timeout: Task<Void, Never>
        var waiters: [CheckedContinuation<Result<CheckoutCard, CheckoutCardSubmitError>, Never>]
    }

    var billingAddress: CheckoutBillingAddressCollection = .collected()
    private var page: BridgeResponder?
    private var pending: PendingSubmit?
    private let waitForTimeout: @Sendable () async throws -> Void

    /// Creates a controller.
    public convenience init() {
        self.init(waitForTimeout: { try await Task.sleep(nanoseconds: 60_000_000_000) })
    }

    init(waitForTimeout: @escaping @Sendable () async throws -> Void) {
        self.waitForTimeout = waitForTimeout
    }

    /// Saves the new card or selects the saved card, and returns the card.
    ///
    /// If a value is missing or is not valid, the form marks the field and the method throws
    /// ``CheckoutCardSubmitError/invalid(_:message:)``.
    ///
    /// A call during a submit waits for that submit and gets the same result. If you cancel the task that calls this
    /// method, the submit continues.
    public func submit() async throws(CheckoutCardSubmitError) -> CheckoutCard {
        let outcome = await withCheckedContinuation { waiter in
            if pending == nil {
                startSubmit(waiter)
            } else {
                pending?.waiters.append(waiter)
            }
        }
        return try outcome.get()
    }

    private func startSubmit(_ waiter: CheckedContinuation<Result<CheckoutCard, CheckoutCardSubmitError>, Never>) {
        guard let page, isReady else { return waiter.resume(returning: .failure(.notReady)) }
        let request = SubmitRequest(requestId: UUID().uuidString, billingDetails: billingAddress.submittedDetails)
        let timeout = Task { [weak self, waitForTimeout] in
            guard (try? await waitForTimeout()) != nil else { return }
            self?.finish(request.requestId, with: .failure(.timedOut))
        }
        pending = PendingSubmit(requestId: request.requestId, timeout: timeout, waiters: [waiter])
        isSubmitting = true
        Task {
            guard await !page.post("payment-method:submit", request) else { return }
            finish(request.requestId, with: .failure(.notReady))
        }
    }

    private var isReady: Bool {
        switch state {
        case .newCard, .savedCard: true
        case .loading, .unavailable: false
        }
    }

    func connect(to page: BridgeResponder) {
        self.page = page
        reset(to: .loading)
    }

    func disconnect(from page: BridgeResponder) {
        guard self.page === page else { return }
        self.page = nil
        reset(to: .loading)
    }

    func fail(retriable: Bool, message: String) {
        Logger.checkout.error(LogEvents.paymentMethodUnavailable, attributes: [
            "retriable": String(retriable),
            "message": message
        ])
        page = nil
        reset(to: .unavailable(retriable: retriable, message: message))
    }

    func update(_ newState: CheckoutCardFormState, from page: BridgeResponder) {
        guard self.page === page else { return }
        if state == .loading {
            Logger.checkout.info(LogEvents.paymentMethodReady)
        }
        state = newState
    }

    func finish(_ requestId: String, with outcome: Result<CheckoutCard, CheckoutCardSubmitError>) {
        guard let submit = pending, submit.requestId == requestId else {
            return Logger.checkout.warning(LogEvents.paymentMethodSubmitLate, attributes: ["outcome": outcome.logName])
        }
        Logger.checkout.info(LogEvents.paymentMethodSubmitFinished, attributes: ["outcome": outcome.logName])
        submit.timeout.cancel()
        pending = nil
        isSubmitting = false
        submit.waiters.forEach { $0.resume(returning: outcome) }
    }

    private func reset(to newState: CheckoutCardFormState) {
        state = newState
        if let pending {
            finish(pending.requestId, with: .failure(.cancelled))
        }
    }
}

private extension CheckoutBillingAddressCollection {
    @MainActor
    var submittedDetails: BillingDetails<BillingAddressPayload>.Wrapped? {
        guard case .supplied(let address) = self else { return nil }
        let payload = address().map { BillingAddressPayload(CheckoutBillingAddressPrefill($0)) }
        return BillingDetails(address: payload ?? BillingAddressPayload()).billingDetails
    }
}

private extension Result<CheckoutCard, CheckoutCardSubmitError> {
    var logName: String {
        switch self {
        case .success: "card"
        case .failure(.invalid): "invalid"
        case .failure(.failed): "failed"
        case .failure(.notReady): "not-ready"
        case .failure(.timedOut): "timed-out"
        case .failure(.cancelled): "cancelled"
        }
    }
}
