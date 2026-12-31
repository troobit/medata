import Foundation
import Records
import Testing
@testable import FoodLookup

/// A match kept in an event's `detail` (lookup 2.7, 2.8, 3.4).
struct LookupDetailTests {
    private static let read = Date(timeIntervalSince1970: 1_798_700_000)
    private static let page = URL(string: "https://example.com/menu?dish=pie%20and%20mash")

    @Test(arguments: [FoodSource.Kind.quickAdd, .table, .publisher, .model, .estimate])
    func aMatchGoesToADetailAndBack(kind: FoodSource.Kind) throws {
        let source = FoodSource(kind: kind, name: "Source, 1", page: Self.page, read: Self.read)
        let weight = FoodSource(kind: .table, name: "Portions, 2", read: Self.read)
        for amount in [
            nil, MatchedAmount(servings: 2, grams: 160, isStated: false, source: weight), MatchedAmount(grams: 80.5, isStated: true, source: nil),
            MatchedAmount(servings: 1.5, grams: nil, isStated: true, source: source),
            MatchedAmount(grams: 573.68, isStated: true, source: weight, millilitres: 568),
        ] {
            for figure in [NutrientFigure.per100Grams(47.8), .perServing(0), .per100Millilitres(2.7)] {
                let alcohol: NutrientFigure? = figure == .perServing(0) ? nil : figure
                let match = FoodMatch(food: "Pie", figure: figure, alcohol: alcohol, source: source, amount: amount)
                // As text and back, which is how an event keeps it.
                let stored = try JSONDecoder().decode(Detail.Value.self, from: JSONEncoder().encode(match.detail(asked: FoodQuestion(food: "pie"), place: nil)))
                #expect(FoodMatch(detail: stored) == match)
            }
        }
    }

    @Test func theKeysAreThoseOfTheDesign() {
        let source = FoodSource(kind: .publisher, name: "Maker", page: Self.page, read: Self.read)
        let match = FoodMatch(
            food: "Stout", figure: .per100Grams(3.2), protein: .per100Grams(0.4), alcohol: .per100Grams(3.3), source: source,
            amount: MatchedAmount(grams: 573.68, isStated: true, source: FoodSource(kind: .table, name: "Densities", read: Self.read), millilitres: 568)
        )
        #expect(match.detail(asked: FoodQuestion(food: "Pints of the Stout"), place: "The Pub") == .object([
            "food": .string("Stout"), "per_100_g": .number(3.2), "alcohol_per_100_g": .number(3.3),
            "asked": .string("pint stout"), "place": .string("The Pub"),
            "source": .object([
                "kind": .string("publisher"), "name": .string("Maker"), "page": .string("https://example.com/menu?dish=pie%20and%20mash"),
                "read": .string("2026-12-31T06:53:20Z"),
            ]),
            "servings": .number(1), "grams": .number(573.68), "stated": .bool(true), "millilitres": .number(568),
            "amount_source": .object(["kind": .string("table"), "name": .string("Densities"), "read": .string("2026-12-31T06:53:20Z")]),
        ]))
    }

    @Test(arguments: [nil, "", " "])
    func aPlaceThatNamesNoneIsLeftOut(place: String?) {
        let source = FoodSource(kind: .table, name: "Table")
        let match = FoodMatch(food: "Pie", figure: .perServing(1), source: source, amount: nil)
        guard case .object(let values) = match.detail(asked: FoodQuestion(food: "pie"), place: place) else { Issue.record("no object"); return }
        #expect(Set(values.keys) == ["food", "per_serving", "source", "asked"])
    }

    @Test func aValueItDidNotWriteGivesNil() {
        let source: Detail.Value = .object(["kind": .string("table"), "name": .string("Table")])
        let unknown: Detail.Value = .object(["kind": .string("oracle"), "name": .string("Table")])
        for value: Detail.Value in [
            .string("Pie"), .object([:]),
            .object(["food": .string("Pie"), "per_100_g": .number(1), "source": unknown]),
            .object(["food": .string("Pie"), "source": source]),
            .object(["food": .string("Pie"), "per_100_g": .number(1), "per_serving": .number(1), "source": source]),
            .object(["food": .string("Pie"), "per_100_g": .number(1), "source": source, "servings": .number(1)]),
            .object([
                "food": .string("Pie"), "per_100_g": .number(1), "source": source, "servings": .number(1), "stated": .bool(true),
                "amount_source": unknown,
            ]),
        ] {
            #expect(FoodMatch(detail: value) == nil)
        }
    }
}
