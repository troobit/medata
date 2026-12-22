import XCTest

/// The change-food sheet and `Add a food` on the stub build (estimation 9.8, 10.2 to 10.7, 10.10 to
/// 10.12). The stub's white rice ranks every other solid food level, so its suggestions are the
/// first five in food-list order: brown rice, pasta, white bread, wholemeal bread, boiled potato.
final class ChangeFoodTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    private func payloads() throws -> [String] {
        try AppDatabase(directory: directory).texts("SELECT payload FROM meal_correction ORDER BY sequence")
    }

    // MARK: The shortlist (9.8, 10.3, 10.4, 10.6)

    @MainActor
    func testChangingOneFoodFromTheShortlistAndRecordingTakesFourTaps() throws {
        let app = XCUIApplication.meals(directory: directory)
        app.openCapture()
        app.takeMeal()                                                  // 1
        app.openChangeFood(1)                                           // 2
        let first = app.buttons["Shortlist.1"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["ShortlistHeading"].label, "Suggested")
        XCTAssertEqual(first.label, "Brown rice")
        first.tap()                                                     // 3
        XCTAssertTrue(app.changeFoodSheet.waitForNonExistence(timeout: 5), "choosing a shortlist entry closes the sheet")
        XCTAssertEqual(app.meal("FoodName.1").label, "1 Brown rice")

        app.recordMeal()                                                // 4
        let payload = try XCTUnwrap(try payloads().first)
        for part in [#""brown_rice""#, #""position":1"#, #""heading":"suggested""#] {
            XCTAssertTrue(payload.contains(part), "\(payload) holds \(part)")
        }
    }

    @MainActor
    func testTheSheetListsTheShortlistAllFoodsNotInTheDatabaseAndRemove() throws {
        let app = XCUIApplication.meals(directory: directory)
        app.openCapture()
        app.takeMeal()
        app.openChangeFood(1)
        XCTAssertTrue(app.buttons["Shortlist.5"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Shortlist.6"].exists, "five at most")
        XCTAssertTrue(app.staticTexts["All foods"].exists)
        app.scrollSheet(to: app.buttons["RemoveFood"])
        XCTAssertTrue(app.buttons["NotInDatabase"].exists)
        XCTAssertFalse(app.buttons["NotInDatabase"].isEnabled, "it names the food with the typed text")
        XCTAssertFalse(app.buttons["KeepEstimate"].exists, "an unchanged row has nothing to keep")

        app.searchFoods("Milk")
        XCTAssertTrue(app.buttons["NotInDatabase"].isEnabled)
        XCTAssertFalse(app.buttons["AllFoods.milk"].waitForExistence(timeout: 2), "only foods of the detected food's kind")
    }

    @MainActor
    func testAFoodFromAllFoodsKeepsItsSourceAndBecomesTheFirstRecentChoice() throws {
        let app = XCUIApplication.meals(directory: directory)
        app.openCapture()
        app.takeMeal()
        app.openChangeFood(1)
        app.searchFoods("chi")
        let chips = app.buttons["AllFoods.chips"]
        XCTAssertTrue(chips.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Shortlist.1"].exists, "a search shows the matching foods")
        chips.tap()
        XCTAssertTrue(app.changeFoodSheet.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.meal("FoodName.1").label, "1 Chips")
        app.recordMeal()
        XCTAssertTrue(try XCTUnwrap(try payloads().first).contains(#""allFoods""#))

        app.openCapture()
        app.takeMeal()
        app.openChangeFood(1)
        XCTAssertTrue(app.buttons["Shortlist.1"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["Shortlist.1"].label, "Chips", "the food chosen before comes first")
        XCTAssertEqual(app.buttons["Shortlist.2"].label, "Brown rice")
        XCTAssertEqual(app.staticTexts["ShortlistHeading"].label, "Suggested")
    }

    // MARK: Not in the database, keep and restore (10.2, 10.7, 10.10)

    @MainActor
    func testNotInTheDatabaseNamesTheFoodWithTheTypedTextAndKeepsItsAmountAndCarbohydrate() throws {
        let app = XCUIApplication.meals(directory: directory)
        app.openCapture()
        app.takeMeal()
        let (amount, carbs) = (app.meal("FoodAmount.1").label, app.meal("FoodCarbs.1").label)
        app.openChangeFood(1)
        app.searchFoods("Mushroom risotto")
        let named = app.buttons["NotInDatabase"]
        XCTAssertTrue(named.waitForExistence(timeout: 5) && named.isEnabled)
        named.tap()
        XCTAssertTrue(app.changeFoodSheet.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.meal("FoodName.1").label, "1 Mushroom risotto")
        XCTAssertEqual(app.meal("FoodAmount.1").label, amount)
        XCTAssertEqual(app.meal("FoodCarbs.1").label, carbs)
    }

    @MainActor
    func testAChangedRowOffersKeepTheEstimateAndARemovedRowRestore() throws {
        let app = XCUIApplication.meals(directory: directory)
        app.openCapture()
        app.takeMeal()
        let total = app.meal("MealTotal")
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        let estimated = total.label

        app.openChangeFood(1)
        XCTAssertTrue(app.buttons["Shortlist.2"].waitForExistence(timeout: 5))
        app.buttons["Shortlist.2"].tap()
        XCTAssertEqual(app.meal("FoodName.1").label, "1 Pasta")
        app.openChangeFood(1)
        let keep = app.buttons["KeepEstimate"]
        app.scrollSheet(to: keep)
        XCTAssertEqual(keep.label, "Keep White rice")
        keep.tap()
        XCTAssertTrue(app.changeFoodSheet.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.meal("FoodName.1").label, "1 White rice")
        XCTAssertEqual(total.label, estimated)

        app.openChangeFood(1)
        app.scrollSheet(to: app.buttons["RemoveFood"])
        app.buttons["RemoveFood"].tap()
        XCTAssertTrue(app.changeFoodSheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(total.waitForNonExistence(timeout: 5), "a removed food is outside the total")
        XCTAssertTrue(app.meal("FoodName.1").exists, "its row stays")
        XCTAssertEqual(app.record.label, "Record")

        app.openChangeFood(1)
        app.scrollSheet(to: app.buttons["RestoreFood"])
        app.buttons["RestoreFood"].tap()
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        XCTAssertEqual(total.label, estimated)
    }

    @MainActor
    func testASwipeRevealsRemoveAndOnARemovedRowRestore() throws {
        let app = XCUIApplication.meals(directory: directory)
        app.openCapture()
        app.takeMeal()
        let total = app.meal("MealTotal")
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        let estimated = total.label
        let row = app.cells.containing(.button, identifier: "FoodName.1").firstMatch

        row.swipeLeft()
        XCTAssertFalse(app.changeFoodSheet.exists, "the swipe reveals an action and opens nothing")
        app.buttons["Remove"].tap()
        XCTAssertTrue(total.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.meal("FoodName.1").exists)

        row.swipeLeft()
        app.buttons["Restore"].tap()
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        XCTAssertEqual(total.label, estimated)
    }

    // MARK: Unknown food and Add a food (10.11, 10.12)

    @MainActor
    func testTheUnknownFoodRowHasNoAmountControlsUntilAFoodIsChosenFromEitherKind() throws {
        let app = XCUIApplication.meals(directory: directory, environment: ["MEDATA_ESTIMATE": "meal=unknown"])
        app.openCapture()
        app.takeMeal()
        XCTAssertTrue(app.meal("FoodAmount.1").label.hasSuffix(" cm³"))
        XCTAssertFalse(app.meal("FoodCarbs.1").exists)
        XCTAssertFalse(app.buttons["FoodStepper.1-Increment"].exists)

        app.openChangeFood(1)
        XCTAssertFalse(app.staticTexts["ShortlistHeading"].exists, "an empty shortlist has no section")
        app.searchFoods("Milk")
        XCTAssertTrue(app.buttons["AllFoods.milk"].waitForExistence(timeout: 5), "an Unknown food row lists liquids")
        app.clearSearch()
        app.searchFoods("Chips")
        let chips = app.buttons["AllFoods.chips"]
        XCTAssertTrue(chips.waitForExistence(timeout: 5), "and solids")
        chips.tap()
        XCTAssertTrue(app.changeFoodSheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.meal("FoodCarbs.1").waitForExistence(timeout: 5))
        XCTAssertTrue(app.meal("FoodAmount.1").label.hasSuffix(" g"))
        XCTAssertTrue(app.buttons["FoodStepper.1-Increment"].exists)
        XCTAssertTrue(app.meal("MealTotal").exists)
    }

    @MainActor
    func testAddAFoodListsTheSolidFoodsAndAddsARowCaptionedAddedWithTheGramEditorOpen() throws {
        let app = XCUIApplication.meals(directory: directory)
        app.openCapture()
        app.takeMeal()
        let add = app.buttons["AddFood"]
        app.mealReview.swipeUp()
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(app.changeFoodSheet.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["NotInDatabase"].exists)
        app.searchFoods("Milk")
        XCTAssertFalse(app.buttons["AllFoods.milk"].waitForExistence(timeout: 2), "solid foods only")
        app.clearSearch()
        app.searchFoods("Banana")
        let banana = app.buttons["AllFoods.banana"]
        XCTAssertTrue(banana.waitForExistence(timeout: 5))
        banana.tap()
        XCTAssertTrue(app.changeFoodSheet.waitForNonExistence(timeout: 5))

        XCTAssertEqual(app.meal("FoodName.2").label, "2 Banana")
        XCTAssertEqual(app.meal("FoodCaption.2").label, "added")
        let grams = app.textFields["FoodGrams.2"]
        XCTAssertTrue(grams.waitForExistence(timeout: 5), "the gram editor is open")
        XCTAssertEqual(grams.value as? String, "80", "at one serving")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
    }
}
