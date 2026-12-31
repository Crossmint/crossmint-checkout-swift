//
//  SecureBrowser.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import AuthenticationServices
import UIKit

@MainActor
final class SecureBrowser: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let window: UIWindow
    private var session: ASWebAuthenticationSession?
    private var caller: CheckedContinuation<Result<Void, CardNetworkCheckError>, Never>?

    private init(window: UIWindow) {
        self.window = window
    }

    static func open(_ page: URL, over anchor: UIView) async throws(CardNetworkCheckError) {
        guard page.scheme?.lowercased() == "https", let window = anchor.window else { throw .couldNotOpenPage }
        let browser = SecureBrowser(window: window)
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { browser.start(page, for: $0) }
        } onCancel: {
            Task { @MainActor in browser.cancel() }
        }
        try result.get()
    }

    private func start(_ page: URL, for caller: CheckedContinuation<Result<Void, CardNetworkCheckError>, Never>) {
        self.caller = caller
        guard !Task.isCancelled else { return finish(.failure(.cancelled)) }
        let session = ASWebAuthenticationSession(url: page, callbackURLScheme: nil) { @Sendable [weak self] _, error in
            let code = (error as? ASWebAuthenticationSessionError)?.code
            let isClosed = error == nil || code == .canceledLogin
            Task { @MainActor in self?.finish(isClosed ? .success(()) : .failure(.couldNotOpenPage)) }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        self.session = session
        if !session.start() { finish(.failure(.couldNotOpenPage)) }
    }

    private func cancel() {
        session?.cancel()
        finish(.failure(.cancelled))
    }

    private func finish(_ result: Result<Void, CardNetworkCheckError>) {
        caller?.resume(returning: result)
        caller = nil
        session = nil
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        window
    }
}
