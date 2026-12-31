//
//  CrossmintIdentityVerification.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 8/17/26.
//

import SwiftUI

/// A view that shows Crossmint's hosted identity verification (KYC) step.
///
/// The view fills the space the layout gives it. The verification content scrolls inside the view.
/// The Crossmint environment comes from the API key. Attach event handlers with
/// ``onReady(_:)``, ``onComplete(_:)``, ``onCancel(_:)``, and ``onError(_:)``.
///
/// Show the view when the order first has credentials, and pass it the latest ones while it is open.
/// Keep it on screen until ``onComplete(_:)`` or ``onCancel(_:)``, even if the order drops its
/// credentials first. Once it closes, do not show it again for that order.
///
/// A change to the credentials, the appearance, or the locale reloads the page.
///
/// Document capture needs camera access. Add `NSCameraUsageDescription` to your app's Info.plist.
public struct CrossmintIdentityVerification: View {
    private let apiKey: String
    private let credentials: IdentityVerificationCredentials
    private let appearance: CheckoutAppearance?
    private let locale: CheckoutLocale?
    private var onReadyHandler: (() -> Void)?
    private var onCompleteHandler: ((IdentityVerificationStatus) -> Void)?
    private var onCancelHandler: (() -> Void)?
    private var onErrorHandler: ((IdentityVerificationError) -> Void)?
    @Environment(\.colorScheme) private var colorScheme
    @State private var loadColorScheme: ColorScheme?
    private static let surface = LogSurface.identityVerification

    /// Creates an identity verification view.
    ///
    /// - Parameters:
    ///   - apiKey: Your client-side API key. The key starts with `ck_`.
    ///   - credentials: The credentials of the pending verification, from the order.
    ///   - appearance: The visual customization of a Crossmint verification session. Pass the same value as checkout to match it. A Persona inquiry keeps its own look. A `nil` value keeps the default look.
    ///   - locale: The language of the verification UI. A `nil` value uses the default of the hosted page.
    ///   - consoleLogLevel: The minimum level of the SDK messages that reach the system console.
    public init(
        apiKey: String,
        credentials: IdentityVerificationCredentials,
        appearance: CheckoutAppearance? = nil,
        locale: CheckoutLocale? = nil,
        consoleLogLevel: CheckoutLogLevel = .error
    ) {
        Logger.level = consoleLogLevel
        self.apiKey = apiKey
        self.credentials = credentials
        self.appearance = appearance
        self.locale = locale
    }

    /// Adds an action to perform when the verification UI finishes loading.
    public func onReady(_ action: @escaping () -> Void) -> Self {
        var view = self
        view.onReadyHandler = action
        return view
    }

    /// Adds an action to perform when the buyer finishes the verification. The status gives the result.
    public func onComplete(_ action: @escaping (IdentityVerificationStatus) -> Void) -> Self {
        var view = self
        view.onCompleteHandler = action
        return view
    }

    /// Adds an action to perform when the buyer dismisses the verification flow.
    public func onCancel(_ action: @escaping () -> Void) -> Self {
        var view = self
        view.onCancelHandler = action
        return view
    }

    /// Adds an action to perform when the verification fails. `retriable` shows if a new attempt can work.
    public func onError(_ action: @escaping (IdentityVerificationError) -> Void) -> Self {
        var view = self
        view.onErrorHandler = action
        return view
    }

    public var body: some View {
        Group {
            switch verificationUrlResult {
            case .success(let url):
                HostedWebView(
                    url: url,
                    navigationPolicy: .crossmintMainFrame(resolvedHost: URL(string: url)?.host ?? ""),
                    allowsMediaCapture: true,
                    isScrollEnabled: true,
                    injectsViewportScript: false,
                    logAttributes: logAttributes,
                    onMessage: { body, _ in handle(body) },
                    onLoadFailure: { message, _ in
                        onErrorHandler?(IdentityVerificationError(
                            retriable: false,
                            reason: .widgetUnavailable,
                            message: message
                        ))
                    }
                )
            case .failure(let error):
                CheckoutErrorView(error: error, surface: Self.surface)
            }
        }
        .onAppear {
            if loadColorScheme == nil {
                loadColorScheme = colorScheme
            }
        }
    }

    private var logAttributes: [String: String] {
        credentials.logAttributes.merging([
            "surface": Self.surface.rawValue,
            "hasAppearance": String(appearance != nil),
            "locale": locale?.rawValue ?? "default"
        ]) { $1 }
    }

    @MainActor
    func handle(_ messageBody: Any) {
        guard let event = IdentityVerificationEvent(messageBody: messageBody) else { return }
        let attributes = credentials.logAttributes
        switch event {
        case .ready:
            Logger.checkout.info(LogEvents.identityReady, attributes: attributes)
            onReadyHandler?()
        case .completed(let status):
            Logger.checkout.info(LogEvents.identityCompleted, attributes: attributes.merging(["status": status.rawValue]) { $1 })
            onCompleteHandler?(status)
        case .cancelled:
            Logger.checkout.info(LogEvents.identityCancelled, attributes: attributes)
            onCancelHandler?()
        case .failed(let error):
            Logger.checkout.error(LogEvents.identityError, attributes: attributes.merging([
                "reason": error.reason.rawValue,
                "retriable": String(error.retriable),
                "message": error.message
            ]) { $1 })
            onErrorHandler?(error)
        }
    }

    private var verificationUrlResult: Result<String, Error> {
        Result { try generateVerificationUrl(colorScheme: loadColorScheme ?? colorScheme) }
    }

    func generateVerificationUrl(colorScheme: ColorScheme = .light) throws -> String {
        let environment = try CheckoutEnvironment(apiKey: apiKey)
        DataDogConfig.configure(for: environment)

        var queryItems: [URLQueryItem] = []
        queryItems.append(URLQueryItem(name: "credentials", value: try credentials.toJSON()))
        if let appearance {
            queryItems.append(URLQueryItem(
                name: "appearance",
                value: try appearance.toJSON(userInfo: [.checkoutColorScheme: colorScheme])
            ))
        }
        if let locale {
            queryItems.append(URLQueryItem(name: "locale", value: locale.rawValue))
        }
        queryItems.append(URLQueryItem(name: "apiKey", value: apiKey))
        queryItems.append(try HostedPageURL.sdkMetadataItem())

        return try HostedPageURL.build(
            host: environment.crossmintHost,
            path: "/sdk/unstable/identity-verification",
            queryItems: queryItems
        )
    }
}
