//
//  CrossmintProtectedInput.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import SwiftUI

/// A field that collects a private value for an agent checkout, for example a password.
///
/// The value goes to Crossmint and never reaches your app. Your app gets an identifier of the value.
///
/// The view shows only the input. Show the label, the button, and the error text yourself. To disable the field, use
/// `disabled(_:)`.
///
/// The field reloads when you change the API key, the field, the controller, or the appearance. The buyer then loses
/// the value that they entered. A new token does not clear the field. When the buyer or the question changes, give
/// the view a new `id(_:)`.
///
/// ```swift
/// struct PasswordView: View {
///     let jwt: String
///     let field: ProtectedInputField
///     let onCollect: (String) -> Void
///     @StateObject private var controller = CrossmintProtectedInputController()
///     @State private var message: String?
///
///     var body: some View {
///         Text(field.label)
///         CrossmintProtectedInput(
///             apiKey: "ck_production_...",
///             jwt: jwt,
///             field: field,
///             controller: controller,
///             isInvalid: message != nil
///         )
///         if let message { Text(message) }
///         Button("Continue") { Task { await collect() } }
///             .disabled(!controller.isReady)
///     }
///
///     private func collect() async {
///         message = nil
///         do {
///             onCollect(try await controller.collect())
///         } catch .cancelled {
///         } catch {
///             message = error.localizedDescription
///         }
///     }
/// }
/// ```
public struct CrossmintProtectedInput: View {
    private struct LoadIdentity: Hashable {
        let url: URL
        let apiKey: String
        let controller: ObjectIdentifier
    }

    private let apiKey: String
    private let jwt: String
    private let field: ProtectedInputField
    private let controller: CrossmintProtectedInputController
    private let isInvalid: Bool
    private let appearance: CheckoutAppearance?
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @State private var loadColorScheme: ColorScheme?
    private static let initialHeight: CGFloat = 48
    @State private var height = Self.initialHeight
    private static let pageGutter: CGFloat = 4
    private static let surface = LogSurface.protectedInput

    /// Creates a protected field.
    ///
    /// - Parameters:
    ///   - apiKey: Your client-side API key. The key starts with `ck_`.
    ///   - jwt: The token of the buyer from your own authentication provider. Crossmint Auth tokens do not work.
    ///   - field: The field from the agent checkout response.
    ///   - controller: The controller that collects the value. Keep it in a `@StateObject`.
    ///   - isInvalid: A Boolean value that shows the field as not valid.
    ///   - appearance: The visual customization. A `nil` value keeps the default look.
    ///   - consoleLogLevel: The minimum level of the SDK messages that reach the system console.
    public init(
        apiKey: String,
        jwt: String,
        field: ProtectedInputField,
        controller: CrossmintProtectedInputController,
        isInvalid: Bool = false,
        appearance: CheckoutAppearance? = nil,
        consoleLogLevel: CheckoutLogLevel = .error
    ) {
        Logger.level = consoleLogLevel
        self.apiKey = apiKey
        self.jwt = jwt
        self.field = field
        self.controller = controller
        self.isInvalid = isInvalid
        self.appearance = appearance
    }

    public var body: some View {
        Group {
            switch pageUrlResult {
            case .success(let url):
                let identity = LoadIdentity(url: url, apiKey: apiKey, controller: ObjectIdentifier(controller))
                hostedWebView(for: url, isEnabled: isEnabled)
                    .id(identity)
                    .frame(height: height)
                    .padding(-Self.pageGutter)
                    .onChange(of: identity) { _ in height = Self.initialHeight }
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

    func hostedWebView(for url: URL, isEnabled: Bool = true) -> HostedWebView {
        HostedWebView(
            url: url.absoluteString,
            navigationPolicy: .page(url),
            injectsViewportScript: false,
            reloadsAfterProcessTermination: true,
            logAttributes: ["surface": Self.surface.rawValue],
            onMessage: { body, page in handle(body, from: page) },
            onLoadFailure: { _, _ in controller.fail() },
            onUpdate: {
                controller.update(
                    apiKey: apiKey,
                    jwt: jwt,
                    fieldState: .init(disabled: !isEnabled, invalid: isInvalid)
                )
            },
            onPageClosed: { page in controller.disconnect(from: page) }
        )
    }

    private func handle(_ messageBody: Any, from page: BridgeResponder) {
        guard let event = ProtectedInputEvent(messageBody: messageBody) else { return }
        switch event {
        case .heightChanged(let reported):
            height = reported
            if page.acceptOnce(ProtectedInputEvent.Name.heightChanged.rawValue) {
                controller.connect(to: page)
            }
        case .fieldLoading(let requestId):
            controller.collectAgain(requestId)
        case .answered(let requestId, let outcome):
            controller.finish(requestId, with: outcome)
        }
    }

    private var pageUrlResult: Result<URL, Error> {
        Result { try generatePageUrl(colorScheme: loadColorScheme ?? colorScheme) }
    }

    func generatePageUrl(colorScheme: ColorScheme = .light) throws -> URL {
        let environment = try CheckoutEnvironment(apiKey: apiKey)
        DataDogConfig.configure(for: environment)
        guard !jwt.isEmpty else { throw CheckoutError.invalidConfiguration("jwt is required") }

        var queryItems = [URLQueryItem(name: "field", value: field.json)]
        if let appearance {
            queryItems.append(URLQueryItem(
                name: "appearance",
                value: try appearance.toJSON(userInfo: [.checkoutColorScheme: colorScheme])
            ))
        }

        return try HostedPageURL.buildPage(
            host: environment.crossmintHost,
            path: "/sdk/unstable/protected-input",
            queryItems: queryItems
        )
    }
}
