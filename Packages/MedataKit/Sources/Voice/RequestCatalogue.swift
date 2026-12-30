import Foundation
import Records

/// `Requests.json` decoded: the one description of what can be said, the values each request takes
/// and what it records (10.4). The parser reads it; the tools and the script are held to it by tests.
public struct RequestCatalogue: Decodable, Sendable {
    /// The file is part of the module, so one that does not decode is a fault of the build.
    public static let bundled: RequestCatalogue = {
        do {
            guard let url = Bundle.module.url(forResource: "Requests", withExtension: "json") else {
                fatalError("Requests.json is not in the bundle")
            }
            return try JSONDecoder().decode(RequestCatalogue.self, from: Data(contentsOf: url))
        } catch {
            fatalError("Requests.json does not decode: \(error)")
        }
    }()

    public var requests: [Described]

    public func described(_ name: String) -> Described? {
        requests.first { $0.request == name }
    }

    /// One request, with the title and description a person is shown for it.
    public struct Described: Decodable, Sendable {
        public var request, title, description, records: String
        public var values: [Value]
        public var examples: [Example]
    }

    public struct Value: Decodable, Sendable {
        public var name, type, description: String
        /// The least and the greatest, both taken.
        public var range: [Double]?
        /// Each option as it is stored, with the words that say it.
        public var options: [String: [String]]?
        /// Each option with the words it is misheard as.
        public var heardAs: [String: [String]]?
        public var required: Bool
        /// The question put for this value; nil for one never asked for.
        public var ask: String?
    }

    /// A sentence and the values it gives. A value left out was not said and is not to be filled in.
    public struct Example: Decodable, Sendable {
        public var say: String
        /// A time is minutes from the moment of speaking: `-20 min`.
        public var expect: [String: Detail.Value]
        /// The value still missing, which is asked for.
        public var asks: String?
        /// The further records of a sentence that holds several.
        public var also: [Also]?
    }

    public struct Also: Decodable, Sendable {
        public var request: String
        public var expect: [String: Detail.Value]
    }
}
