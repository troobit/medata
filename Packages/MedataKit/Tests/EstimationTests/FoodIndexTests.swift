import Foundation
import Testing
@testable import Estimation

/// The order and the search of the foods the change-food sheet and `Add a food` list (10.3, 10.12).
struct FoodIndexTests {
    private let database: FoodDatabase
    private let index: FoodIndex

    init() throws {
        database = try Fixtures.foodDatabase()
        index = FoodIndex(database.foods)
    }

    private func names(_ text: String, _ kind: FoodKind? = nil) -> [String] {
        index.foods(kind, matching: text).map(\.name)
    }

    private func isByName(_ names: [String]) -> Bool {
        let folded = names.map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        return folded == folded.sorted()
    }

    @Test func anEmptySearchGivesEveryFoodOfTheKindByName() {
        for text in ["", "  "] {
            for kind in [FoodKind.solid, .liquid, nil] {
                let foods = index.foods(kind, matching: text)
                #expect(Set(foods.map(\.id)) == Set(database.foods.filter { kind == nil || $0.kind == kind }.map(\.id)))
                #expect(foods.count > (kind == .liquid ? 100 : 1900))
                #expect(isByName(foods.map(\.name)))
            }
        }
        // The food list's foods stand among the rest.
        #expect(names("chips").contains("Chips"))
    }

    @Test func aSearchFindsNamesThatHoldEveryWordInAnyOrder() {
        #expect(names("naan bread") == ["Bread, naan, peshwari naan, takeaway and retail", "Bread, naan, retail"])
        #expect(names("bread, naan") == names("NAAN  Bread "))
        #expect(names("naan custard").isEmpty)
        // The keyboard's curly apostrophe finds CoFID's straight one.
        #expect(names("shepherd’s pie").contains("Shepherd's pie, homemade"))
        #expect(names("creme").contains { $0.contains("Crème") })
    }

    @Test func namesThatBeginWithTheFirstWordComeFirstEachPartByName() throws {
        let found = names("chick")
        let split = try #require(found.firstIndex { !$0.hasPrefix("Chick") })
        #expect(found.first?.hasPrefix("Chick") == true)
        #expect(try split < #require(found.firstIndex(of: "Beans, chick peas, Kabuli, whole, dried, boiled in unsalted water")))
        #expect(found[split...].allSatisfy { !$0.hasPrefix("Chick") })
        #expect(isByName(Array(found[..<split])) && isByName(Array(found[split...])))
        // The first word typed decides, not the others.
        #expect(names("pie apple").first?.hasPrefix("Pie, apple") == true)
        #expect(names("apple pie").first?.hasPrefix("Pie") == true)
    }

    @Test func aSearchKeepsToTheKind() {
        #expect(names("soup", .solid).allSatisfy { !$0.hasPrefix("Soup") })
        #expect(names("soup", .liquid).contains("Soup"))
    }
}
