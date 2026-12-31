<div align="center">
  <a href="https://www.crossmint.com">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="images/crossmint-logo-dark.svg">
      <img src="images/crossmint-logo-light.svg" alt="Crossmint" width="320">
    </picture>
  </a>

  <h1>Crossmint Checkout SDK for Swift</h1>

  <p>
    Add the Crossmint checkout, identity verification and offramp to your iOS app.
    <br />
    <br />
    <a href="https://docs.crossmint.com/onramp/quickstarts/swift">Docs</a>
    ·
    <a href="Examples/CheckoutDemo">Demo App</a>
    ·
    <a href="https://github.com/Crossmint/crossmint-checkout-swift/releases">Releases</a>
    ·
    <a href="https://github.com/Crossmint/crossmint-checkout-swift/issues">Issues</a>
  </p>

  <p>
    <a href="https://github.com/Crossmint/crossmint-checkout-swift/releases"><img src="https://img.shields.io/github/v/release/Crossmint/crossmint-checkout-swift?color=00C768" alt="Latest release"></a>
    <img src="https://img.shields.io/badge/iOS-15%2B-00C768" alt="iOS 15 or later">
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache%202.0-00C768" alt="Apache 2.0 license"></a>
  </p>
</div>

> [!NOTE]
> To create and manage Crossmint wallets in your app, use the [Crossmint Swift SDK](https://github.com/Crossmint/crossmint-swift-sdk).

## Requirements

- iOS 15 or later
- Xcode 26 or later
- A [client API key](https://docs.crossmint.com/introduction/platform/api-keys/client-side), which starts with `ck_`. Never put a server key (`sk_`) in an app.

## Installation

In Xcode, select File > Add Package Dependencies and enter this URL:

```
https://github.com/Crossmint/crossmint-checkout-swift
```

Add the `CrossmintCheckout` product to your app target.

## Quickstart

Create an order on your server with the [Orders API](https://docs.crossmint.com/api-reference/headless/create-order). Then pass its `orderId` and `clientSecret` to the checkout view:

```swift
import SwiftUI
import CrossmintCheckout

struct CheckoutView: View {
    let orderId: String
    let clientSecret: String

    var body: some View {
        CrossmintEmbeddedCheckout(
            apiKey: "<YOUR_CLIENT_API_KEY>",
            orderId: orderId,
            clientSecret: clientSecret
        )
    }
}
```

Identity verification uses the camera, so add `NSCameraUsageDescription` to your app's Info.plist.

## Documentation

- [Choose payment methods](https://docs.crossmint.com/onramp/guides/payment-methods)
- [Customize the appearance](https://docs.crossmint.com/sdk-reference/checkout/swift/structs/checkoutappearance)
- [Show identity verification in your own view](https://docs.crossmint.com/sdk-reference/checkout/swift/structs/crossmintidentityverification)
- [Add the offramp](https://docs.crossmint.com/offramp/quickstarts/swift)
- [Swift API reference](https://docs.crossmint.com/sdk-reference/checkout/swift/structs/crossmintembeddedcheckout)

## Development

Open `Package.swift` in Xcode to work on the package. To run the demo app, open `Examples/CheckoutDemo/CheckoutDemo.xcodeproj` and set your API key, order ID and client secret in `CheckoutDemo/ContentView.swift`.

Run the unit tests on an iOS simulator with the `crossmint-checkout-swift` scheme. `swift test` fails on a Mac because the package supports only iOS.

## Support

Open an [issue](https://github.com/Crossmint/crossmint-checkout-swift/issues) or [contact the Crossmint team](https://www.crossmint.com/contact).

## License

[Apache 2.0](LICENSE)
