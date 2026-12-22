import Foundation

/// One correction, kept beside the estimate and never over it (10.1). The list is append-only:
/// reverting is a further correction (10.2).
public struct Correction: Sendable, Codable, Equatable {
    public var id: UUID
    public var at: Date
    public var author: Author
    public var change: Change

    public init(id: UUID, at: Date, author: Author, change: Change) {
        self.id = id
        self.at = at
        self.author = author
        self.change = change
    }
}

/// Who made a correction: the user, or a remote model by its exact model identifier (10.1).
public enum Author: Sendable, Codable, Equatable {
    case user
    case model(identifier: String)
}

/// What a correction changes (estimation design, Meal state and corrections).
public enum Change: Sendable, Codable, Equatable {
    /// A food from the list or a name typed for `Not in the database` (10.5 to 10.7).
    case food(row: Int, to: FoodChoice, from: ChoiceSource)
    /// The amount shown, in grams (10.8).
    case amount(row: Int, grams: Double)
    case remove(row: Int)
    case restore(row: Int)
    /// `Keep <estimated name>` (10.2).
    case keepEstimate(row: Int)
    /// `Add a food`: a new row, at one serving or 100 g (10.12).
    case add(row: Int, food: String, grams: Double)
    /// `Portion eaten` (10.9).
    case portion(Fraction)
    /// A whole remote answer (12.4).
    case remote(RemoteApplication)
}

/// The food a change of food chose.
public enum FoodChoice: Sendable, Codable, Equatable {
    /// A food-list key.
    case listed(String)
    /// `Not in the database`: the text typed in the search field (10.7).
    case named(String)
}

/// Where a chosen food was in the change-food sheet (10.6).
public enum ChoiceSource: Sendable, Codable, Equatable {
    /// Its position from 1, under the shortlist's heading.
    case shortlist(position: Int, heading: Heading)
    case allFoods
}

/// The shortlist's heading (10.4).
public enum Heading: String, Sendable, Codable {
    case recent, suggested
}

/// `Portion eaten` (10.9).
public enum Fraction: String, Sendable, Codable, CaseIterable {
    case all, threeQuarters, half, quarter

    public var value: Double {
        switch self {
        case .all: 1
        case .threeQuarters: 0.75
        case .half: 0.5
        case .quarter: 0.25
        }
    }
}
