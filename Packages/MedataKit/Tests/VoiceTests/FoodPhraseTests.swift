import FoodLookup
import Testing
import Voice

struct FoodPhraseTests {
    @Test(arguments: [
        ("two muffins", "muffins", FoodAmount.count(2, of: nil)),
        ("one muffin", "muffin", .count(1, of: nil)),
        ("150 grams of rice", "rice", .grams(150)),
        ("150g rice", "rice", .grams(150)),
        ("a hundred and fifty grams of rice", "rice", .grams(150)),
        ("a 30 gram Mars bar", "Mars bar", .grams(30)),
        ("half a kilo of potatoes", "potatoes", .grams(500)),
        ("two slices of toast", "toast", .count(2, of: "slice")),
        ("a slice of toast", "toast", .count(1, of: "slice")),
        ("a glass of milk", "milk", .count(1, of: "glass")),
        ("two glasses of milk", "milk", .count(2, of: "glass")),
        ("200 ml of juice", "juice", .count(200, of: "ml")),
        ("200 millilitres orange juice", "orange juice", .count(200, of: "ml")),
        ("a pint of Guinness", "Guinness", .count(1, of: "pint")),
        ("two pints", "pints", .count(2, of: nil)),
        ("half a muffin", "muffin", .count(0.5, of: nil)),
        ("half a pint", "pint", .count(0.5, of: nil)),
        ("a quarter of a pizza", "pizza", .count(0.25, of: nil)),
        ("three quarters of a pizza", "pizza", .count(0.75, of: nil)),
        ("one and a half muffins", "muffins", .count(1.5, of: nil)),
        ("a muffin and a half", "muffin", .count(1.5, of: nil)),
        ("a couple of biscuits", "biscuits", .count(2, of: nil)),
        ("half a dozen eggs", "eggs", .count(6, of: nil)),
        ("two portions of chips", "chips", .count(2, of: nil)),
        ("rice, 150 grams", "rice", .grams(150)),
        ("150 grams", "", .grams(150)),
    ]) func readsTheAmount(phrase: String, food: String, amount: FoodAmount) {
        let parsed = FoodPhrase.parse(phrase)
        #expect(parsed.question == FoodQuestion(food: food, amount: amount))
        #expect(parsed.statedCarbohydrate == nil)
    }

    /// An amount nobody stated, or stated clearly, is not made up.
    @Test(arguments: [
        ("a muffin", "muffin"), ("an apple", "apple"), ("muffin", "muffin"), ("some rice", "rice"), ("fish and chips", "fish and chips"),
        ("a quarter pounder with cheese", "quarter pounder with cheese"), ("half fat milk", "half fat milk"),
        ("one fifty grams of rice", "rice"), ("0 grams of rice", "rice"),
    ]) func givesNoAmount(phrase: String, food: String) {
        #expect(FoodPhrase.parse(phrase).question == FoodQuestion(food: food))
    }

    @Test(arguments: [
        ("40 grams of carbs", 40, ""), ("40g carbs", 40, ""), ("40 carbs", 40, ""), ("sixty grams of carbohydrate", 60, ""),
        ("a muffin with 40 grams of carbs", 40, "muffin"), ("40 grams of carbs of porridge", 40, "porridge"),
        // Not a figure a record takes: asked for.
        ("40.5 grams of carbs", 0, ""), ("two muffins with 20 grams of carbs each", 0, "two muffins"),
    ]) func readsStatedCarbohydrate(phrase: String, grams: Int, food: String) {
        let parsed = FoodPhrase.parse(phrase)
        #expect(parsed.statedCarbohydrate == grams)
        #expect(parsed.question.food.hasPrefix(food) && parsed.question.food.isEmpty == food.isEmpty)
        #expect(parsed.question.amount == nil)
    }

    /// `low carb` states nothing.
    @Test func carbInANameIsNoFigure() {
        #expect(FoodPhrase.parse("a low carb wrap").statedCarbohydrate == nil)
        #expect(FoodPhrase.parse("a low carb wrap").question.food == "low carb wrap")
    }
}
