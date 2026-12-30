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

/// The search by whole words a spoken or typed description is matched with (lookup 1.2, 3.1).
struct FoodWordsTests {
    private let database: FoodDatabase
    private let index: FoodIndex

    init() throws {
        database = try Fixtures.foodDatabase()
        index = FoodIndex(database.foods)
    }

    private func names(_ description: String) -> [String] {
        index.foods(named: description).map(\.name)
    }

    private func food(_ id: String, _ name: String) -> Food {
        var food = database.foods[0]
        food.id = id
        food.name = name
        return food
    }

    @Test func wordsLoseCaseAccentsEmojiAndPunctuation() {
        #expect(FoodIndex.words("Crème BRÛLÉE") == ["creme", "brulee"])
        #expect(FoodIndex.words("🍺 Stout, Guinness (4%)+") == ["stout", "guinness", "4"])
        #expect(FoodIndex.words("shepherd’s pie") == ["shepherd", "s", "pie"])
        #expect(FoodIndex.words(" ,.🥐 ").isEmpty)
    }

    @Test func theSmallWordsAreDropped() {
        #expect(FoodIndex.words("A bowl of some porridge with an apple and the milk") == ["bowl", "porridge", "apple", "milk"])
    }

    @Test(arguments: [
        ("berries", "berry"), ("sandwiches", "sandwich"), ("peaches", "peach"), ("radishes", "radish"), ("boxes", "box"),
        ("glasses", "glass"), ("glass", "glass"), ("muffins", "muffin"), ("sausages", "sausage"), ("grapes", "grape"),
        ("potatoes", "potato"), ("tomatoes", "tomato"), ("mangoes", "mango"), ("pies", "pie"), ("cookies", "cookie"),
        ("brownies", "brownie"), ("smoothies", "smoothie"), ("cheeses", "cheese"), ("cheese", "cheese"),
        ("quiches", "quiche"), ("brioches", "brioche"), ("mousses", "mousse"), ("gas", "gas"), ("peas", "pea"),
    ])
    func aPluralIsMadeSingular(word: String, singular: String) {
        #expect(FoodIndex.words(word) == [singular])
    }

    @Test func wordsAreComparedWholeAndInAnyOrder() {
        #expect(names("rice").allSatisfy { !$0.lowercased().contains("licorice") && !$0.lowercased().contains("liquorice") })
        #expect(!names("rice").isEmpty)
        #expect(names("ric").isEmpty)
        #expect(names("naan bread") == names("breads, naan"))
        #expect(names("potato").contains { $0.hasPrefix("Potatoes,") })
        #expect(names("naan custard").isEmpty && names("").isEmpty && names("of the").isEmpty)
    }

    @Test func theFewestOtherWordsComeFirstThenTheFoodListsThenTheDatabasesOrder() {
        let foods = [
            food("further_long", "Bread, rye, dark"), food("further_two", "Bread, rye"), food("further_one", "Bread, oat"),
            food("white_bread", "White bread"), food("further_three", "Bread, soda"),
        ]
        #expect(FoodIndex(foods).foods(named: "bread").map(\.id) == [
            "white_bread", "further_two", "further_one", "further_three", "further_long",
        ])
    }

    @Test func aNameThatIsExactlyTheWordsIsReturnedAlone() {
        #expect(names("milk") == ["Milk"])
        #expect(names("a glass of milk").isEmpty)
        #expect(names("guinness") == ["Stout, Guinness"])
        // The juices first, then the mandarins canned in juice.
        #expect(names("orange juice") == [
            "Orange juice, ambient, UHT", "Orange juice, freshly squeezed", "Mandarin oranges, canned in juice, whole contents",
        ])
        #expect(names("lager").count == 6 && names("lager").contains("Shandy, 50% lager, homemade"))
        #expect(FoodIndex([food("a", "Rye bread"), food("b", "Bread, rye"), food("c", "Bread, rye, dark")]).foods(named: "rye bread").map(\.id) == ["a", "b"])
    }

    /// The plural rule may make two names one; they are printed to be looked at (design, Risks).
    @Test func namesThatBecomeTheSameWordsArePrinted() {
        let same = Dictionary(grouping: database.foods, by: { FoodIndex.words($0.name).sorted() }).values.filter { $0.count > 1 }
        for foods in same { print("same words: \(foods.map(\.name).sorted().joined(separator: " | "))") }
    }
}
