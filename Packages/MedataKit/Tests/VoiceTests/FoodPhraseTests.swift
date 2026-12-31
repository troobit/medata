import FoodLookup
import Testing
import Voice

/// A food as it is said, split into the food and its amount (voice 2.2). The amount sets the carbohydrate recorded.
@Suite struct FoodPhraseTests {
    private func question(_ phrase: String) -> FoodQuestion {
        FoodPhrase.parse(phrase).question
    }

    @Test func aCountIsOfTheFoodItself() {
        #expect(question("two muffins") == FoodQuestion(food: "muffins", amount: .count(2, of: nil)))
        #expect(question("2 muffins") == FoodQuestion(food: "muffins", amount: .count(2, of: nil)))
        #expect(question("one and a half bagels") == FoodQuestion(food: "bagels", amount: .count(1.5, of: nil)))
        #expect(question("Two Pints") == FoodQuestion(food: "pints", amount: .count(2, of: nil)))
    }

    @Test func gramsAreGrams() {
        #expect(question("150 grams of rice") == FoodQuestion(food: "rice", amount: .grams(150)))
        #expect(question("150g of rice") == FoodQuestion(food: "rice", amount: .grams(150)))
        #expect(question("150 g rice") == FoodQuestion(food: "rice", amount: .grams(150)))
        #expect(question("a hundred and fifty grams of rice") == FoodQuestion(food: "rice", amount: .grams(150)))
        #expect(question("1 gram of salt") == FoodQuestion(food: "salt", amount: .grams(1)))
    }

    @Test func aCountOfAUnitNamesTheUnitInTheSingular() {
        #expect(question("two slices of toast") == FoodQuestion(food: "toast", amount: .count(2, of: "slice")))
        #expect(question("2 glasses of milk") == FoodQuestion(food: "milk", amount: .count(2, of: "glass")))
        #expect(question("one slice of toast") == FoodQuestion(food: "toast", amount: .count(1, of: "slice")))
    }

    /// A volume is passed as its count and unit; the lookup asks for the weight.
    @Test func aVolumeIsACountAndItsUnit() {
        #expect(question("a glass of milk") == FoodQuestion(food: "milk", amount: .count(1, of: "glass")))
        #expect(question("200 ml of juice") == FoodQuestion(food: "juice", amount: .count(200, of: "ml")))
        #expect(question("200ml of juice") == FoodQuestion(food: "juice", amount: .count(200, of: "ml")))
    }

    @Test func noAmountSaidIsNoAmount() {
        #expect(question("a muffin") == FoodQuestion(food: "muffin"))
        #expect(question("an apple") == FoodQuestion(food: "apple"))
        #expect(question("muffin") == FoodQuestion(food: "muffin"))
        #expect(question("a pint") == FoodQuestion(food: "pint"))
        #expect(question("fish and chips") == FoodQuestion(food: "fish and chips"))
        #expect(question("some cream of tomato soup") == FoodQuestion(food: "cream of tomato soup"))
    }

    @Test func aStatedCarbohydrateIsNotAFood() {
        #expect(FoodPhrase.parse("40 grams of carbs").statedCarbohydrate == 40)
        #expect(FoodPhrase.parse("forty grams of carbohydrate").statedCarbohydrate == 40)
        #expect(FoodPhrase.parse("40g carbs").statedCarbohydrate == 40)
        #expect(FoodPhrase.parse("40 carbs").statedCarbohydrate == 40)
        // Whatever follows, the figure is the stated one and no food's.
        #expect(FoodPhrase.parse("40 grams of carbs for the pasta").statedCarbohydrate == 40)
        // A fraction of a gram is never a weight of a food called carbs.
        #expect(FoodPhrase.parse("40.5 grams of carbs").statedCarbohydrate == 0)
        #expect(FoodPhrase.parse("forty and a half grams of carbs").statedCarbohydrate == 0)
    }

    @Test func aFoodStatesNoCarbohydrate() {
        for phrase in ["a muffin", "150 grams of rice", "two muffins", "40 grams of carrots", "low carb bread"] {
            #expect(FoodPhrase.parse(phrase).statedCarbohydrate == nil, "\(phrase)")
        }
    }
}
