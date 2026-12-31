//
//  SecureBrowserTests.swift
//  CrossmintCheckoutTests
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation
import Testing
import UIKit
@testable import CrossmintCheckout

@MainActor
struct SecureBrowserTests {
    @Test(arguments: ["http://bank.example.com", "bankapp://check", "file:///check", "/check"])
    func refusesAPageThatIsNotHTTPS(address: String) async throws {
        let page = try #require(URL(string: address))
        let window = UIWindow()
        let anchor = UIView()
        window.addSubview(anchor)
        try #require(anchor.window != nil)

        await #expect(throws: CardNetworkCheckError.couldNotOpenPage) {
            try await SecureBrowser.open(page, over: anchor)
        }
    }

    @Test func refusesAnAnchorWithNoWindow() async throws {
        let page = try #require(URL(string: "https://bank.example.com"))

        await #expect(throws: CardNetworkCheckError.couldNotOpenPage) {
            try await SecureBrowser.open(page, over: UIView())
        }
    }
}
