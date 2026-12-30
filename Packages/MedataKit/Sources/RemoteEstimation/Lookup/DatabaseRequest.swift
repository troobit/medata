import Estimation
import FoodLookup
import Foundation
import Platform

/// The one request a public food database is sent for a food (lookup design, Online): no cookie or cache, no
/// redirect followed, one try.
struct DatabaseRequest: Sendable {
    /// As a log line names the database.
    let source: String
    /// `ephemeral`, or a test's.
    let configuration: URLSessionConfiguration
    let log: Log

    /// The reply, or nil on any failure. A log line holds the kind of failure and nothing of the request.
    func reply<Reply: Decodable>(_ type: Reply.Type, to request: URLRequest) async -> Reply? {
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: request), let status = (response as? HTTPURLResponse)?.statusCode else {
            return failed("network_error")
        }
        guard status == 200 else { return failed("\(status)") }
        return (try? JSONDecoder().decode(type, from: data)) ?? failed("invalid")
    }

    private func failed<Reply>(_ code: String) -> Reply? {
        log.lookupFailed(source: source, code: code)
        return nil
    }
}

extension Log {
    /// An online source that gave nothing because it failed. One cancelled because its answer was not needed did not.
    func lookupFailed(source: String, code: String) {
        guard !Task.isCancelled else { return }
        error("online_failed", .named("source", .code(source)), .named("code", .code(code)))
    }
}

/// Whether `text` holds every word of `words`, compared as the names of the phone's foods are.
func holds(_ text: String?, _ words: [String]) -> Bool {
    guard let text else { return false }
    return Set(FoodIndex.words(words.joined(separator: " "))).isSubset(of: FoodIndex.words(text))
}

extension Double {
    /// A figure for 100 g, or nil where no food can have it.
    var per100Grams: NutrientFigure? { (0...100).contains(self) ? .per100Grams(self) : nil }
}
