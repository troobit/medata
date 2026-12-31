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

    // MARK: Whole words (lookup design, Matching words)

    @Test(arguments: [
        ("Crème BRÛLÉE", ["creme", "brulee"]), ("🍕 Pizza, half-and-half!", ["pizza", "half", "half"]),
        ("a slice of the bread with some jam and an egg", ["slice", "bread", "jam", "egg"]), ("shepherd’s pie", ["shepherd", "py"]),
        ("7up", ["7up"]), ("of the 🍕", []), ("", []),
    ])
    func wordsAreFoldedAndThoseThatNameNoFoodAreDropped(text: String, words: [String]) {
        #expect(FoodIndex.words(text) == words)
    }

    @Test(arguments: [
        ("berries", "berry"), ("sandwiches", "sandwich"), ("muffins", "muffin"), ("dishes", "dish"), ("boxes", "box"), ("glasses", "glass"),
        ("potatoes", "potato"), ("pies", "pie"), ("cookies", "cookie"), ("quiches", "quiche"), ("cheeses", "cheese"), ("mousses", "mousse"),
    ])
    func aPluralIsItsSingular(plural: String, singular: String) {
        #expect(FoodIndex.words(plural) == FoodIndex.words(singular))
    }

    /// A maker's or a shop's name is written both ways: `Sainsbury's` on its signs, `Sainsburys` in a list of shops.
    @Test(arguments: [("Sainsbury's", "Sainsburys"), ("McDonald’s", "MCDONALDS"), ("Shepherd's pie", "shepherds pie")])
    func aPossessiveIsTheSameWithAndWithoutItsApostrophe(with: String, without: String) {
        #expect(FoodIndex.words(with) == FoodIndex.words(without))
    }

    @Test func aSingularThatEndsInSStays() {
        #expect(FoodIndex.words("gas glass") == ["gas", "glass"])
        #expect(FoodIndex.words("berries sandwiches muffins") == ["berry", "sandwich", "muffin"])
    }

    /// Foods of the database under other names, in this order.
    private func small(_ names: [(id: String, name: String)]) throws -> FoodIndex {
        let any = try #require(database.foods.first)
        return FoodIndex(names.map { id, name in
            var food = any
            (food.id, food.name) = (id, name)
            return food
        })
    }

    @Test func aDescriptionIsFoundByWholeWordsInAnyOrder() throws {
        let index = try small([("x_1", "Licorice"), ("x_2", "Rice, fried, egg"), ("x_3", "Egg")])
        #expect(index.foods(named: "rice").map(\.id) == ["x_2"])
        #expect(index.foods(named: "Egg fried rice").map(\.id) == ["x_2"])
        #expect(index.foods(named: "fried noodles").isEmpty)
        #expect(index.foods(named: "ric").isEmpty)
        #expect(index.foods(named: "some of the").isEmpty && index.foods(named: "").isEmpty)
    }

    @Test func theBestHasTheFewestOtherWordsThenIsOfTheFoodListThenIsFirst() throws {
        let index = try small([
            ("x_1", "Rice, wild, boiled"), ("x_2", "Rice, red"), ("x_3", "Rice, black"), ("brown_rice", "Brown rice"), ("white_rice", "White rice"),
        ])
        #expect(index.foods(named: "rice").map(\.id) == ["brown_rice", "white_rice", "x_2", "x_3", "x_1"])
    }

    @Test func aFoodOfExactlyTheWordsIsTheOnlyAnswer() throws {
        let index = try small([("x_1", "Milk, whole"), ("x_2", "Milk"), ("x_3", "Whole milk"), ("x_4", "Milk pudding")])
        #expect(index.foods(named: "a milk").map(\.id) == ["x_2"])
        #expect(index.foods(named: "whole milk").map(\.id) == ["x_1", "x_3"])
    }

    @Test func theDatabasesFoodsAreFoundByTheirNames() {
        #expect(index.foods(named: "milk").map(\.name) == ["Milk"])
        #expect(index.foods(named: "Guinness").map(\.name) == ["Stout, Guinness"])
        // The third is mandarins canned in juice, a solid, which holds the words too.
        #expect(index.foods(named: "orange juice").map(\.name).prefix(2) == ["Orange juice, ambient, UHT", "Orange juice, freshly squeezed"])
        #expect(index.foods(named: "orange juice").count { $0.kind == .liquid } == 2)
        #expect(index.foods(named: "lager").count == 6)
        #expect(index.foods(named: "boiled potatoes").first?.id == "boiled_potato")
    }

    /// For reading: different names the rule makes one, where a search for either gives both.
    @Test func namesThatBecomeTheSameWordsArePrinted() {
        let same = Dictionary(grouping: database.foods.map(\.name)) { FoodIndex.words($0).sorted() }.values.filter { $0.count > 1 }
        for names in same.map({ $0.sorted().joined(separator: " = ") }).sorted() { print("same words:", names) }
    }
}
