import FoodLookup
import Foundation
import Records
import Testing

/// A match as keys of an event's `detail` (lookup 2.1, 2.2, 2.7).
struct LookupDetailTests {
    private static let read = Date(timeIntervalSince1970: 1_800_000_000)
    private static let page = URL(string: "https://example.test/food/1?a=b")!

    private static func source(_ kind: FoodSource.Kind, page: URL? = nil) -> FoodSource {
        FoodSource(kind: kind, name: "Source of \(kind.rawValue)", page: page, read: read)
    }

    private static let matches: [FoodMatch] = [FoodSource.Kind.quickAdd, .table, .publisher, .model, .estimate].flatMap { kind in
        let online = kind == .publisher || kind == .model
        let carbohydrate = source(kind, page: online ? page : nil)
        let serving = FoodSource(kind: .table, name: "Portions, Muffins", read: read + 1)
        return [
            FoodMatch(food: "Muffin", figure: .per100Grams(47.8), source: carbohydrate, amount: nil),
            FoodMatch(
                food: "Muffin", figure: .per100Grams(47.8), source: carbohydrate,
                amount: MatchedAmount(servings: 2, grams: 200, isStated: true, source: serving)
            ),
            FoodMatch(
                food: "Muffin", figure: .per100Grams(47.8), source: carbohydrate,
                amount: MatchedAmount(grams: 80, isStated: true, source: nil)
            ),
            FoodMatch(
                food: "Pie", figure: .perServing(31.5), source: carbohydrate,
                amount: MatchedAmount(servings: 2, grams: nil, isStated: false, source: carbohydrate)
            ),
        ]
    }

    @Test(arguments: matches)
    func aMatchGoesToDetailAndBackUnchanged(match: FoodMatch) {
        #expect(FoodMatch(detail: match.detail) == match)
    }

    @Test func theKeysAreThoseOfTheDataModel() {
        let serving = FoodSource(kind: .table, name: "Portions, Muffins", read: Self.read)
        let match = FoodMatch(
            food: "Muffin", figure: .per100Grams(47.8), protein: .per100Grams(5), fat: .per100Grams(19.5),
            source: Self.source(.publisher, page: Self.page),
            amount: MatchedAmount(servings: 2, grams: 200, isStated: false, source: serving)
        )

        #expect(match.detail == .object([
            "food": .string("Muffin"),
            "per_100_g": .number(47.8),
            "source": .object([
                "kind": .string("publisher"), "name": .string("Source of publisher"),
                "page": .string("https://example.test/food/1?a=b"), "read": .string("2027-01-15T08:00:00Z"),
            ]),
            "servings": .number(2),
            "grams": .number(200),
            "stated": .bool(false),
            "amount_source": .object([
                "kind": .string("table"), "name": .string("Portions, Muffins"), "read": .string("2027-01-15T08:00:00Z"),
            ]),
        ]))
        // Protein and fat are the intake's own fields, not the lookup's (records 3.2).
        #expect(FoodMatch(detail: match.detail)?.protein == nil)
        #expect(FoodMatch(detail: match.detail)?.fat == nil)
    }

    @Test func aFigureForAServingHasItsOwnKey() {
        let match = FoodMatch(food: "Pie", figure: .perServing(31.5), source: Self.source(.quickAdd), amount: nil)
        guard case .object(let object) = match.detail else { Issue.record("not an object"); return }
        #expect(Set(object.keys) == ["food", "per_serving", "source"])
    }

    @Test func aMatchByVolumeKeepsItsMillilitresAndItsDensitysSource() {
        let density = FoodSource(kind: .table, name: "density of Beer", read: Self.read)
        let match = FoodMatch(
            food: "Stout, Guinness", figure: .per100Grams(3.2), source: Self.source(.table),
            amount: MatchedAmount(grams: 573.68, isStated: true, source: density, millilitres: 568)
        )
        let kept = FoodMatch(detail: match.detail)
        #expect(kept?.amount?.millilitres == 568)
        #expect(kept?.amount?.source == density)
        #expect(kept == match)
    }

    /// The value as it is after the database: stored as text and read back.
    @Test func theValueSurvivesBeingStored() throws {
        let match = Self.matches[1]
        let stored = try JSONEncoder().encode(match.detail)
        #expect(FoodMatch(detail: try JSONDecoder().decode(Detail.Value.self, from: stored)) == match)
    }

    private func changed(_ change: (inout [String: Detail.Value]) -> Void) -> FoodMatch? {
        guard case .object(var object) = Self.matches[1].detail else { return nil }
        change(&object)
        return FoodMatch(detail: .object(object))
    }

    @Test func aValueThatIsNotAMatchGivesNil() {
        #expect(changed { _ in } != nil)
        #expect(changed { $0["source"] = .object(["kind": .string("rumour"), "name": .string("A")]) } == nil)
        #expect(changed { $0["amount_source"] = .object(["kind": .string("rumour"), "name": .string("A")]) } == nil)
        #expect(changed { $0["food"] = nil } == nil)
        #expect(changed { $0["source"] = nil } == nil)
        #expect(changed { $0["per_100_g"] = nil } == nil)
        // Which of two figures was meant cannot be told.
        #expect(changed { $0["per_serving"] = .number(3) } == nil)
        // Half an amount is not a match with no amount.
        #expect(changed { $0["servings"] = nil } == nil)
        #expect(changed { $0["stated"] = nil } == nil)
        #expect(FoodMatch(detail: .string("muffin")) == nil)
    }
}
