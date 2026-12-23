import Estimation
import Foundation

/// What the developer wrote of a screen, with where and when (training 10.7, 10.8). One JSON file
/// under `developer/notes/`, beside its screenshot.
public struct Note: Sendable, Codable, Equatable, Identifiable {
    public struct Screenshot: Sendable, Codable, Equatable {
        /// The file's name in the same folder.
        public var file: String
        public var sha256: String
    }

    public let id: UUID
    /// Kept to the second.
    public var createdAt: Date
    /// The path of the page in the inventory it was raised from; an entry sheet's ends in its mode.
    public var screen: String
    /// Exactly as entered.
    public var text: String
    public var buildStamp: String
    /// Set by the store, from the image it is given; nothing where none could be taken.
    public internal(set) var screenshot: Screenshot?
    /// Nothing for a note raised anywhere but on a meal or a capture refusal.
    public var link: Link?

    public init(id: UUID = UUID(), createdAt: Date, screen: String, text: String, buildStamp: String, link: Link? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.screen = screen
        self.text = text
        self.buildStamp = buildStamp
        self.link = link
    }
}

extension Note {
    /// What a note raised from meal review, meal detail or a capture refusal is about (10.8).
    public struct Link: Sendable, Codable, Equatable {
        /// Of the attempt, which is its meal's too. Nothing where `refusalReason` stands in its place.
        public let attempt: UUID?
        /// Of a refusal made before the estimator ran, which has no attempt.
        public let refusalReason: String?
        /// Nothing where no estimate was showing.
        public let displayed: Displayed?
        /// The carbohydrate the developer says the meal had, in whole grams from 0 to 999.
        public let statedCarbohydrate: Int?

        public init(attempt: UUID, displayed: Displayed?, statedCarbohydrate: Int? = nil) {
            self.attempt = attempt
            refusalReason = nil
            self.displayed = displayed
            self.statedCarbohydrate = statedCarbohydrate
        }

        /// `error` stands for a failure that names no kind.
        public init(refusal: Refusal, statedCarbohydrate: Int? = nil) {
            attempt = nil
            refusalReason = switch refusal {
            case .reason(let reason): reason.rawValue
            case .error(let kind): kind ?? "error"
            }
            displayed = nil
            self.statedCarbohydrate = statedCarbohydrate
        }
    }

    /// An estimate as the screen showed it, the user's corrections included, in grams.
    public struct Displayed: Sendable, Codable, Equatable {
        public struct Food: Sendable, Codable, Equatable {
            public var name: String
            public var grams: Double?
            public var carbohydrate: Double?

            public init(name: String, grams: Double?, carbohydrate: Double?) {
                self.name = name
                self.grams = grams
                self.carbohydrate = carbohydrate
            }
        }

        public var total: Double?
        public var foods: [Food]

        public init(total: Double?, foods: [Food]) {
            self.total = total
            self.foods = foods
        }
    }
}

// MARK: the file

extension Note {
    public init(json: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self = try decoder.decode(Note.self, from: json)
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}
