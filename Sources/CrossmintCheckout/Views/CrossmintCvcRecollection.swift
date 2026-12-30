//
//  CrossmintCvcRecollection.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import SwiftUI

/// A form that asks the buyer for the security code (CVC) of a saved card again.
///
/// Crossmint keeps the security code of a saved card for a limited time. Show this form when a payment with the card
/// needs the security code again. The form does not explain itself, so tell the buyer why they must enter the code.
///
/// The form has its own button. Crossmint collects the security code, so it never reaches your app.
///
/// The view takes the height of the form. The form reloads when you change the API key, the token, the card, or the
/// appearance. The buyer then loses the code that they entered.
///
/// ```swift
/// CrossmintCvcRecollection(apiKey: "ck_production_...", jwt: jwt, paymentMethodId: card.id)
///     .onComplete { retryPayment() }
///     .onError { error in print("Security code error: \(error.message)") }
/// ```
public struct CrossmintCvcRecollection: View {
    private struct LoadIdentity: Hashable {
        let url: URL
        let jwt: String
    }

    private let apiKey: String
    private let jwt: String
    private let paymentMethodId: String
    private let appearance: CheckoutAppearance?
    private var onCompleteHandler: (() -> Void)?
    private var onErrorHandler: ((CvcRecollectionError) -> Void)?
    @Environment(\.colorScheme) private var colorScheme
    @State private var loadColorScheme: ColorScheme?
    @State private var reportedConfigurationError: String?
    private static let initialHeight: CGFloat = 200
    @State private var height = Self.initialHeight
    private static let surface = LogSurface.cvcRecollection

    /// Creates a security code form.
    ///
    /// - Parameters:
    ///   - apiKey: Your client-side API key. The key starts with `ck_`.
    ///   - jwt: The token of the buyer from your own authentication provider. Crossmint Auth tokens do not work.
    ///   - paymentMethodId: The identifier of the saved card.
    ///   - appearance: The visual customization. A `nil` value keeps the default look.
    ///   - consoleLogLevel: The minimum level of the SDK messages that reach the system console.
    public init(
        apiKey: String,
        jwt: String,
        paymentMethodId: String,
        appearance: CheckoutAppearance? = nil,
        consoleLogLevel: CheckoutLogLevel = .error
    ) {
        Logger.level = consoleLogLevel
        self.apiKey = apiKey
        self.jwt = jwt
        self.paymentMethodId = paymentMethodId
        self.appearance = appearance
    }

    /// Adds an action to perform after Crossmint saves the new security code. It runs once per load.
    public func onComplete(_ action: @escaping () -> Void) -> Self {
        var view = self
        view.onCompleteHandler = action
        return view
    }

    /// Adds an action to perform when something goes wrong. The form can stay on screen after an error.
    public func onError(_ action: @escaping (CvcRecollectionError) -> Void) -> Self {
        var view = self
        view.onErrorHandler = action
        return view
    }

    public var body: some View {
        Group {
            switch pageUrlResult {
            case .success(let url):
                let identity = LoadIdentity(url: url, jwt: jwt)
                hostedWebView(for: url)
                    .id(identity)
                    .frame(height: height)
                    .onChange(of: identity) { _ in height = Self.initialHeight }
            case .failure(let error):
                CheckoutErrorView(error: error, surface: Self.surface)
                    .task(id: error.localizedDescription) {
                        guard reportedConfigurationError != error.localizedDescription else { return }
                        reportedConfigurationError = error.localizedDescription
                        onErrorHandler?(CvcRecollectionError(
                            retriable: false,
                            reason: .invalidConfiguration,
                            message: error.localizedDescription
                        ))
                    }
            }
        }
        .onAppear {
            if loadColorScheme == nil {
                loadColorScheme = colorScheme
            }
        }
    }

    func hostedWebView(for url: URL) -> HostedWebView {
        HostedWebView(
            url: url.absoluteString,
            navigationPolicy: .page(url),
            isScrollEnabled: true,
            injectsViewportScript: false,
            reloadsAfterProcessTermination: true,
            logAttributes: ["surface": Self.surface.rawValue],
            onMessage: { body, page in handle(body, from: page) },
            onLoadFailure: { message, statusCode in
                report(CvcRecollectionError(loadFailure: message, statusCode: statusCode))
            }
        )
    }

    private func handle(_ messageBody: Any, from page: BridgeResponder) {
        guard let event = CvcRecollectionEvent(messageBody: messageBody) else { return }
        switch event {
        case .credentialsRequired:
            Task { await page.post("auth:set", AuthPayload(jwt: jwt)) }
        case .heightChanged(let reported):
            height = reported
        case .completed:
            guard page.acceptOnce(CvcRecollectionEvent.Name.completed.rawValue) else { return }
            Logger.checkout.info(LogEvents.cvcRecollectionCompleted)
            onCompleteHandler?()
        case .failed(let error):
            report(error)
        }
    }

    private func report(_ error: CvcRecollectionError) {
        Logger.checkout.error(LogEvents.cvcRecollectionError, attributes: [
            "reason": error.reason.rawValue,
            "retriable": String(error.retriable),
            "message": error.message
        ])
        onErrorHandler?(error)
    }

    private var pageUrlResult: Result<URL, Error> {
        Result { try generatePageUrl(colorScheme: loadColorScheme ?? colorScheme) }
    }

    func generatePageUrl(colorScheme: ColorScheme = .light) throws -> URL {
        let environment = try CheckoutEnvironment(apiKey: apiKey)
        DataDogConfig.configure(for: environment)
        guard !jwt.isEmpty else { throw CheckoutError.invalidConfiguration("jwt is required") }

        var queryItems = [
            URLQueryItem(name: "paymentMethodId", value: paymentMethodId),
            URLQueryItem(name: "auth", value: "message"),
            URLQueryItem(name: "apiKey", value: apiKey),
            try HostedPageURL.sdkMetadataItem()
        ]
        if let appearance {
            queryItems.append(URLQueryItem(
                name: "appearance",
                value: try appearance.toJSON(userInfo: [.checkoutColorScheme: colorScheme])
            ))
        }

        return try HostedPageURL.buildPage(
            host: environment.crossmintHost,
            path: "/sdk/unstable/cvc-recollection",
            queryItems: queryItems
        )
    }
}
