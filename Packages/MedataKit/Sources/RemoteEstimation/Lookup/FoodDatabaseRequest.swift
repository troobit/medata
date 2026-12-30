import Estimation
import FoodLookup
import Foundation
import Platform

/// What the two public food databases share: how they are asked, and how a figure is read.
enum FoodDatabaseRequest {
    /// The session of both (lookup 4.1): no cookie or cache is kept or sent.
    static func configured(_ configuration: URLSessionConfiguration) -> URLSessionConfiguration {
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return configuration
    }

    /// The reply's JSON object, from one try that follows no redirect; nil on any failure. A line
    /// holds the source and a code, never the request, which names a food and may hold a key.
    static func object(
        _ request: URLRequest, from source: String, configuration: URLSessionConfiguration, log: Log
    ) async -> [String: Any]? {
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var code = "network"
        if let (data, response) = try? await session.data(for: request), let status = (response as? HTTPURLResponse)?.statusCode {
            if status != 200 {
                code = "\(status)"
            } else if let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                return object
            } else {
                code = "invalid"
            }
        }
        // A request the lookup stopped waiting for is in its own line.
        if !Task.isCancelled { failed(source, code, log) }
        return nil
    }

    static func failed(_ source: String, _ code: String, _ log: Log) {
        log.info("online_failed", .named("source", .code(source)), .code(code))
    }

    /// A figure in grams, from 0 to `most`; nil for anything else.
    static func grams(_ value: Any?, upTo most: Double = 100) -> Double? {
        guard let value = value as? Double, value >= 0, value <= most else { return nil }
        return value
    }

    /// Whether the text holds every one of the words, compared whole.
    static func text(_ text: String, holds words: [String]) -> Bool {
        Set(FoodIndex.words(text)).isSuperset(of: words)
    }
}
