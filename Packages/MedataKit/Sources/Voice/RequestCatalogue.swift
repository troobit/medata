import Foundation
import Records

/// The description of what can be said, decoded from `Requests.json` (voice design, The description).
/// The parser reads its kind words, mishearings and questions here; the tools and the script are
/// held to it by tests.
public struct RequestCatalogue: Decodable, Sendable {
    /// `Requests.json`, decoded once. The file is the module's own resource, so a failure is a fault of the build.
    public static let bundled: RequestCatalogue = {
        guard let file = Bundle.module.url(forResource: "Requests", withExtension: "json"),
            let catalogue = try? JSONDecoder().decode(RequestCatalogue.self, from: Data(contentsOf: file))
        else { preconditionFailure("Requests.json is missing from the Voice module or does not decode") }
        return catalogue
    }()

    public var requests: [Described]

    public func described(_ name: String) -> Described? {
        requests.first { $0.request == name }
    }

    /// One request: what it is called, what it records, the values it takes and sentences that ask for it.
    public struct Described: Decodable, Sendable {
        public var request, records: String
        /// What a tool that takes the request is called and described as; nil for a request that only opens a page.
        public var title, description: String?
        public var values: [Value]
        public var examples: [Example]
    }

    /// One value of a request. `type` is `whole number`, `number to one decimal place`, `one of`,
    /// `time not later than now` or `words`.
    public struct Value: Decodable, Sendable {
        public var name, type: String
        /// What the value is called and described as, to whatever fills it in.
        public var title, description: String?
        /// The least and the greatest, both allowed.
        public var range: [Double]?
        /// For `one of`: each kind as it is recorded, with the words that mean it, itself among them.
        public var options: [String: [String]]?
        /// Words the phone has heard in place of a kind.
        public var heardAs: [String: [String]]?
        public var required: Bool
        /// The question asked where the value is missing.
        public var ask: String
    }

    /// A sentence and the values it should give. A value absent from `expect` was not said.
    ///
    /// A time is `-20 min`, that long before now, or `14:05`, today's. A food's `food` is its words
    /// without the amount, which is given beside it as `FoodPhrase` reads it: `grams`, or `count`
    /// with its `unit` where one was said.
    public struct Example: Decodable, Sendable {
        public var say: String
        public var expect: [String: Detail.Value]
        /// The value that is asked for, where the sentence lacks one or gives one outside its range.
        public var asks: String?
        /// The records the same sentence holds after the first, in the order said.
        public var also: [Also]?
    }

    public struct Also: Decodable, Sendable {
        public var request: String
        public var expect: [String: Detail.Value]
    }
}
