import Foundation

/// One correction, kept beside the estimate and never over it (10.1).
public struct Correction: Sendable, Codable, Equatable, Identifiable {
    public var id: UUID
    public var at: Date
    public var author: Author
    public var change: Change

    public init(id: UUID = UUID(), at: Date = Date(), author: Author = .user, change: Change) {
        self.id = id
        self.at = at
        self.author = author
        self.change = change
    }
}

/// Who made a correction: the user, or a remote model by its exact model identifier.
public enum Author: Sendable, Codable, Equatable {
    case user
    case model(identifier: String)
}

public enum Change: Sendable, Codable, Equatable {
    /// 10.5, 10.6, 10.7.
    case food(row: Int, to: FoodChoice, from: ChoiceSource)
    /// The grams the row is to show (10.8).
    case amount(row: Int, grams: Double)
    case remove(row: Int)
    case restore(row: Int)
    /// `Keep <estimated name>` (10.2).
    case keepEstimate(row: Int)
    /// A new row with the number `row`, of a food by its key (10.12).
    case add(row: Int, food: String, grams: Double)
    /// `Portion eaten` (10.9).
    case portion(Fraction)
    /// The rows of one food are shown apart, or as one again (10.17).
    case split(rows: [Int])
    case merge(rows: [Int])
    /// One correction for a whole remote answer (12.4).
    case remote(RemoteApplication)
}

/// A food from the list by its key, or `Not in the database` with the name typed.
public enum FoodChoice: Sendable, Codable, Equatable {
    case listed(String)
    case named(String)
}

/// Where in the change-food sheet a chosen food came from (10.6).
public enum ChoiceSource: Sendable, Codable, Equatable {
    case shortlist(position: Int, heading: Heading)
    case allFoods
}

/// How the shortlist was headed (10.4).
public enum Heading: String, Sendable, Codable {
    case recent, suggested
}

/// The part of the meal eaten (10.9).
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
