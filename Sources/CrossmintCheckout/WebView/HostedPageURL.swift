//
//  HostedPageURL.swift
//  CrossmintCheckout
//
//  Created by Tomás Martins on 8/20/26.
//

import Foundation

enum HostedPageURL {
    static func sdkMetadataItem() throws -> URLQueryItem {
        let sdkMetadata: [String: String] = [
            "name": SDKVersion.name,
            "version": SDKVersion.version
        ]
        return URLQueryItem(name: "sdkMetadata", value: try sdkMetadata.toJSON())
    }

    static func build(host: String, path: String, queryItems: [URLQueryItem]) throws -> String {
        guard var components = URLComponents(string: "https://\(host)\(path)") else {
            throw CheckoutError.invalidConfiguration("Invalid base URL")
        }
        components.queryItems = queryItems
        guard let url = components.url?.absoluteString else {
            throw CheckoutError.invalidConfiguration("Failed to construct URL")
        }
        // The page reads the query with URLSearchParams, which turns a literal + into a space.
        return url.replacingOccurrences(of: "+", with: "%2B")
    }

    static func buildPage(host: String, path: String, queryItems: [URLQueryItem]) throws -> URL {
        let url = try build(host: host, path: path, queryItems: queryItems)
        guard let pageUrl = URL(string: url) else {
            throw CheckoutError.invalidConfiguration("Failed to construct URL")
        }
        return pageUrl
    }
}
