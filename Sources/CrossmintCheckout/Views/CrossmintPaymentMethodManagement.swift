//
//  CrossmintPaymentMethodManagement.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 12/30/26.
//

import SwiftUI

/// A form that saves a card or selects a saved card.
///
/// The form has no submit button. Show your own button and call
/// ``CrossmintPaymentMethodManagementController/submit()`` from it. Crossmint collects the card data, so the card
/// number never reaches your app.
///
/// The form asks for a billing address by default. To change this, set `billingAddress`.
///
/// The view takes the height of the form. The form reloads when you change the token, the controller, the mode, the
/// address fields, the prefilled address, the appearance, or the locale. The buyer then loses the values that they
/// entered.
///
/// ```swift
/// struct SaveCardView: View {
///     let jwt: String
///     let onSave: (CheckoutCard) -> Void
///     @StateObject private var controller = CrossmintPaymentMethodManagementController()
///     @State private var message: String?
///
///     var body: some View {
///         ScrollView {
///             CrossmintPaymentMethodManagement(apiKey: "ck_production_...", jwt: jwt, controller: controller)
///             if let message { Text(message) }
///             Button("Save card") { Task { await save() } }
///                 .disabled(!controller.canSubmit)
///         }
///     }
///
///     private func save() async {
///         do {
///             onSave(try await controller.submit())
///         } catch .cancelled {
///         } catch {
///             message = error.localizedDescription
///         }
///     }
/// }
/// ```
public struct CrossmintPaymentMethodManagement: View {
    private struct LoadIdentity: Hashable {
        let url: URL
        let jwt: String
        let controller: ObjectIdentifier
    }

    private let apiKey: String
    private let jwt: String
    private let controller: CrossmintPaymentMethodManagementController
    private let mode: CheckoutCardMode
    private let billingAddress: CheckoutBillingAddressCollection
    private let appearance: CheckoutAppearance?
    private let locale: CheckoutLocale?
    @Environment(\.colorScheme) private var colorScheme
    @State private var loadColorScheme: ColorScheme?
    private static let initialHeight: CGFloat = 500
    @State private var height = Self.initialHeight
    private static let surface = LogSurface.paymentMethodManagement

    /// Creates a card form.
    ///
    /// - Parameters:
    ///   - apiKey: Your client-side API key. The key starts with `ck_`.
    ///   - jwt: The token of the buyer from your own authentication provider. Crossmint Auth tokens do not work.
    ///   - controller: The controller that shows the state of the form and submits it. Keep it in a `@StateObject`.
    ///   - mode: The cards that the buyer can submit.
    ///   - billingAddress: The source of the billing address of a new card.
    ///   - appearance: The visual customization. A `nil` value keeps the default look.
    ///   - locale: The language of the form. A `nil` value uses the device language, else English.
    ///   - consoleLogLevel: The minimum level of the SDK messages that reach the system console.
    public init(
        apiKey: String,
        jwt: String,
        controller: CrossmintPaymentMethodManagementController,
        mode: CheckoutCardMode = .newCard,
        billingAddress: CheckoutBillingAddressCollection = .collected(),
        appearance: CheckoutAppearance? = nil,
        locale: CheckoutLocale? = nil,
        consoleLogLevel: CheckoutLogLevel = .error
    ) {
        Logger.level = consoleLogLevel
        self.apiKey = apiKey
        self.jwt = jwt
        self.controller = controller
        self.mode = mode
        self.billingAddress = billingAddress
        self.appearance = appearance
        self.locale = locale
    }

    public var body: some View {
        Group {
            switch pageUrlResult {
            case .success(let url):
                let identity = LoadIdentity(url: url, jwt: jwt, controller: ObjectIdentifier(controller))
                hostedWebView(for: url)
                    .id(identity)
                    .frame(height: height)
                    .onChange(of: identity) { _ in height = Self.initialHeight }
            case .failure(let error):
                CheckoutErrorView(error: error, surface: Self.surface)
                    .task(id: error.localizedDescription) {
                        controller.fail(retriable: false, message: error.localizedDescription)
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
            logAttributes: ["surface": Self.surface.rawValue, "locale": locale?.rawValue ?? "default"],
            onMessage: { body, page in handle(body, from: page) },
            onLoadFailure: { message, statusCode in
                controller.fail(retriable: (statusCode ?? 500) >= 500, message: message)
            },
            onUpdate: { controller.billingAddress = billingAddress },
            onPageOpened: { page in controller.connect(to: page) },
            onPageClosed: { page in controller.disconnect(from: page) }
        )
    }

    @MainActor
    func handle(_ messageBody: Any, from page: BridgeResponder) {
        guard let event = PaymentMethodEvent(messageBody: messageBody) else { return }
        switch event {
        case .credentialsRequired:
            controller.connect(to: page)
            Task {
                await page.post("auth:set", AuthPayload(jwt: jwt))
                await page.post("handshakeRequest", HandshakePayload(requestVerificationId: UUID().uuidString))
            }
        case .handshakeAnswered(let id):
            Task { await page.post("handshakeComplete", HandshakePayload(requestVerificationId: id)) }
        case .heightChanged(let reported):
            height = reported
        case .stateChanged(let state):
            controller.update(state, from: page)
        case .submitAnswered(let answer):
            controller.finish(answer.requestId, with: answer.outcome)
        }
    }

    private var pageUrlResult: Result<URL, Error> {
        Result { try generatePageUrl(colorScheme: loadColorScheme ?? colorScheme) }
    }

    func generatePageUrl(colorScheme: ColorScheme = .light) throws -> URL {
        let environment = try CheckoutEnvironment(apiKey: apiKey)
        DataDogConfig.configure(for: environment)
        guard !jwt.isEmpty else { throw CheckoutError.invalidConfiguration("jwt is required") }

        var queryItems = [
            URLQueryItem(name: "auth", value: "message"),
            URLQueryItem(name: "apiKey", value: apiKey),
            try HostedPageURL.sdkMetadataItem(),
            URLQueryItem(name: "hideSubmitButton", value: "true"),
            URLQueryItem(name: "hostShowsSubmitErrors", value: "true"),
            URLQueryItem(name: "allowedPaymentMethodTypes", value: try ["card"].toJSON()),
            URLQueryItem(name: "allowedModes", value: try mode.allowedModes.toJSON()),
            URLQueryItem(name: "fields", value: try BillingDetails(address: billingAddress.field).toJSON())
        ]
        if case .collected(let prefill?, _) = billingAddress {
            queryItems.append(URLQueryItem(
                name: "defaultValues",
                value: try BillingDetails(address: BillingAddressPayload(prefill)).toJSON()
            ))
        }
        if let appearance {
            queryItems.append(URLQueryItem(
                name: "appearance",
                value: try appearance.toJSON(userInfo: [.checkoutColorScheme: colorScheme])
            ))
        }
        if let locale {
            queryItems.append(URLQueryItem(name: "locale", value: locale.rawValue))
        }

        return try HostedPageURL.buildPage(
            host: environment.crossmintHost,
            path: "/sdk/unstable/payment-method-management",
            queryItems: queryItems
        )
    }
}

private extension CheckoutCardMode {
    var allowedModes: [String] {
        switch self {
        case .newCard: ["new"]
        case .savedOrNewCard: ["new", "existing"]
        }
    }
}

private extension CheckoutBillingAddressCollection {
    var field: AddressField {
        switch self {
        case .collected(_, let line2): .shown(line2: line2.rawValue)
        case .supplied, .omitted: .hidden
        }
    }
}
