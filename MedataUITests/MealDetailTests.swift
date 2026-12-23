import XCTest

/// Meal detail on the stub build (estimation 7.5, 7.6, 8.4, 8.7, 10.1, 10.2, 11.1 to 11.5). Each test
/// records the stub's white rice unchanged and opens it from Records, in a data directory of its own.
final class MealDetailTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    /// The stub meal recorded unchanged, then its detail opened from Records.
    @MainActor
    private func recordedMeal(environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication.meals(directory: directory, environment: environment)
        app.openCapture()
        app.takeMeal()
        app.recordMeal()
        app.openMealDetail()
        XCTAssertTrue(app.meal("FoodName.1").waitForExistence(timeout: 5))
        return app
    }

    /// Waits for the meal to hold `count` corrections.
    private func waitForCorrections(_ count: Int64) -> Bool {
        let deadline = Date.now + 5
        while Date.now < deadline {
            if (try? AppDatabase(directory: directory).rows(in: "meal_correction")) == count {
                return true
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    // MARK: Corrections written as they are made (10.1, 11.2, 11.3)

    @MainActor
    func testTheStepperTheGramEditorAndThePortionAreWrittenAsMadeAndChangeTheRecordsRow() {
        let app = recordedMeal()
        let total = app.meal("MealTotal")
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        let estimated = total.label

        app.buttons["FoodStepper.1-Increment"].tap()
        XCTAssertNotEqual(total.label(changedFrom: estimated), estimated)
        XCTAssertTrue(waitForCorrections(1))

        let amount = app.buttons["FoodAmount.1"]
        amount.tap()
        XCTAssertTrue(app.keyboards.keys["1"].waitForExistence(timeout: 5))
        for key in ["1", "0", "0"] {
            app.keyboards.keys[key].tap()
        }
        app.buttons["NumberFieldDone"].tap()
        XCTAssertTrue(amount.wait(for: \.label, toEqual: "≈ 2 spoons · 100 g", timeout: 5))
        XCTAssertTrue(waitForCorrections(2))

        let whole = total.label
        app.chooseFromMealMenu("½")
        let half = total.label(changedFrom: whole)
        XCTAssertNotEqual(half, whole)
        XCTAssertTrue(waitForCorrections(3))
        XCTAssertTrue(app.meal("MealCorrected").exists)

        app.navigationBars.buttons.firstMatch.tap()
        let row = app.buttons["RecordRow.meal"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.hasPrefix(half), "\(row.label) follows the page with no reload")
        XCTAssertTrue(row.label.contains("corrected"))
    }

    @MainActor
    func testAChangeOfFoodRemovingRestoringAndAddingAFoodAreWrittenAndAddedFoodsFollow() {
        let app = recordedMeal()
        let total = app.meal("MealTotal")
        XCTAssertTrue(total.waitForExistence(timeout: 5))

        app.openChangeFood(1)
        XCTAssertTrue(app.buttons["Shortlist.1"].waitForExistence(timeout: 5))
        app.buttons["Shortlist.1"].tap()
        XCTAssertTrue(app.meal("FoodName.1").wait(for: \.label, toEqual: "1 Brown rice", timeout: 5))
        XCTAssertTrue(waitForCorrections(1))
        let changed = total.label

        let row = app.cells.containing(.button, identifier: "FoodName.1").firstMatch
        row.swipeLeft()
        app.buttons["Remove"].tap()
        XCTAssertTrue(total.waitForNonExistence(timeout: 5), "a removed food is outside the total")
        XCTAssertTrue(app.meal("FoodName.1").exists, "its row stays")
        XCTAssertTrue(waitForCorrections(2))
        row.swipeLeft()
        app.buttons["Restore"].tap()
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        XCTAssertEqual(total.label, changed, "remove then restore returns the total")
        XCTAssertTrue(waitForCorrections(3))

        app.mealDetail.swipeUp()
        app.buttons["AddFood"].tap()
        XCTAssertTrue(app.changeFoodSheet.waitForExistence(timeout: 5))
        app.searchFoods("Banana")
        XCTAssertTrue(app.buttons["AllFoods.banana"].waitForExistence(timeout: 5))
        app.buttons["AllFoods.banana"].tap()
        XCTAssertTrue(app.meal("FoodName.2").waitForExistence(timeout: 5))
        XCTAssertEqual(app.meal("FoodName.2").label, "2 Banana")
        XCTAssertTrue(app.textFields["FoodGrams.2"].waitForExistence(timeout: 5), "the gram editor is open")
        XCTAssertTrue(waitForCorrections(4))
        XCTAssertEqual(app.foodRowNumbers, [1, 2])
    }

    @MainActor
    func testGramsTypedAreWrittenOnLeavingThePageWithNoTapOnDone() {
        let app = recordedMeal()
        app.type(grams: "123", inRow: 1)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.mealDetail.waitForNonExistence(timeout: 5))
        XCTAssertTrue(waitForCorrections(1))
        app.openMealDetail()
        XCTAssertTrue(app.buttons["FoodAmount.1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["FoodAmount.1"].label.hasSuffix("· 123 g"), app.buttons["FoodAmount.1"].label)
    }

    // MARK: What the page shows (7.6, 11.1, 11.5)

    @MainActor
    func testTheEstimatedLineShowsOnlyWhileTheTotalDiffersAndTheCaptureLineNamesThePathAndTime() throws {
        let app = recordedMeal()
        let total = app.meal("MealTotal")
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        let grams = try XCTUnwrap(total.label.split(separator: " ").first)
        let line = app.meal("MealCaptureLine").label
        XCTAssertNotNil(line.wholeMatch(of: /1-VIEW( · [a-z+]+)? · \d{1,2} [A-Z][a-z]{2,3} \d{4}, \d{2}:\d{2}/), line)
        let estimated = app.meal("MealEstimatedTotal")
        XCTAssertFalse(estimated.exists)

        app.buttons["FoodStepper.1-Increment"].tap()
        XCTAssertTrue(estimated.waitForExistence(timeout: 5))
        XCTAssertEqual(estimated.label, "estimated \(grams) g")
        app.buttons["FoodStepper.1-Decrement"].tap()
        XCTAssertTrue(estimated.waitForNonExistence(timeout: 5), "a change followed by its opposite leaves the total as it was")
        XCTAssertEqual(total.label, "\(grams) g carbs")
    }

    @MainActor
    func testAStubMealIsRecordedSoAndShowsPlaceholderEstimateInMealDetailOnly() throws {
        let app = XCUIApplication.meals(directory: directory)
        app.openCapture()
        app.takeMeal()
        XCTAssertTrue(app.meal("MealTotal").waitForExistence(timeout: 5))
        XCTAssertFalse(app.meal("MealPlaceholder").exists, "not on the review")
        app.recordMeal()
        XCTAssertEqual(try AppDatabase(directory: directory).texts("SELECT stub FROM meal"), ["1"])

        let row = app.recordsMealRow()
        XCTAssertFalse(row.label.contains("Placeholder"), "not on the Records row")
        row.tap()
        XCTAssertTrue(app.mealDetail.waitForExistence(timeout: 5))
        XCTAssertTrue(app.meal("MealPlaceholder").waitForExistence(timeout: 5))

        let photo = app.meal("MealPhoto")
        XCTAssertTrue(photo.waitForValue("none selected"))
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(photo.waitForValue("food 1 selected"), "the outlines come from the meal's mask file")
    }

    @MainActor
    func testTheRecordsRowAndTheGraphDayListRowShowTheMarkersThePageShows() {
        let app = recordedMeal()
        XCTAssertFalse(app.meal("MealCorrected").exists)
        app.buttons["FoodStepper.1-Increment"].tap()
        XCTAssertTrue(app.meal("MealCorrected").waitForExistence(timeout: 5))
        XCTAssertTrue(waitForCorrections(1))

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["RecordRow.meal"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["RecordRow.meal"].firstMatch.label.contains("corrected"))

        app.tabBars.firstMatch.buttons["Graph"].tap()
        XCTAssertTrue(app.buttons["GraphSeries.Records"].waitForExistence(timeout: 5))
        app.buttons["GraphSeries.Records"].tap()
        let day = app.descendants(matching: .any).matching(identifier: "GraphDayRow.meal").firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        XCTAssertTrue(day.label.contains("corrected"), day.label)
        day.tap()
        XCTAssertTrue(app.mealDetail.waitForExistence(timeout: 5))
        XCTAssertTrue(app.meal("MealCorrected").waitForExistence(timeout: 5))
    }

    // MARK: Missing files and failed writes (8.4, 10.1)

    @MainActor
    func testAMealWithNoPhotoFileShowsThePlaceholderAndBlocksNothing() {
        let app = recordedMeal(environment: ["MEDATA_DROP_FILES": "top.heic"])
        XCTAssertTrue(app.meal("MealPhoto").waitForValue("no photo"))
        let total = app.meal("MealTotal")
        let before = total.label
        app.buttons["FoodStepper.1-Increment"].tap()
        XCTAssertNotEqual(total.label(changedFrom: before), before)
    }

    @MainActor
    func testAMealWithNoMaskFileShowsThePhotoWithoutOutlinesAndBlocksNothing() {
        let app = recordedMeal(environment: ["MEDATA_DROP_FILES": "top.mask.png"])
        let photo = app.meal("MealPhoto")
        XCTAssertTrue(photo.waitForValue("none selected"))
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertFalse(photo.waitForValue("food 1 selected", timeout: 2), "no outline to select")
        let total = app.meal("MealTotal")
        let before = total.label
        app.buttons["FoodStepper.1-Increment"].tap()
        XCTAssertNotEqual(total.label(changedFrom: before), before)
    }

    @MainActor
    func testACorrectionWhoseWriteFailsChangesNothingAndShowsCouldntSaveBeneathTheRow() throws {
        let app = recordedMeal(environment: ["MEDATA_REFUSE_WRITES": "meal_correction"])
        let (total, amount) = (app.meal("MealTotal"), app.buttons["FoodAmount.1"])
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        let (totalBefore, amountBefore) = (total.label, amount.label)

        app.buttons["FoodStepper.1-Increment"].tap()
        XCTAssertTrue(app.staticTexts["Couldn't save"].waitForExistence(timeout: 5))
        XCTAssertEqual(total.label, totalBefore)
        XCTAssertEqual(amount.label, amountBefore)
        XCTAssertEqual(try AppDatabase(directory: directory).rows(in: "meal_correction"), 0)
    }

    // MARK: Delete (8.8, 11.2)

    @MainActor
    func testDeleteRemovesTheMealAndItsFilesAndReturnsToTheList() throws {
        let app = recordedMeal()
        XCTAssertEqual(MealFiles.meals(in: directory).count, 1)
        app.chooseFromMealMenu("Delete")
        XCTAssertTrue(app.mealDetail.waitForNonExistence(timeout: 5), "the page pops")
        XCTAssertTrue(app.navigationBars["Records"].waitForExistence(timeout: 5), "back on the list it was opened from")
        XCTAssertFalse(app.buttons["RecordRow.meal"].exists)
        XCTAssertEqual(try AppDatabase(directory: directory).rows(in: "meal"), 0)
        let deadline = Date.now + 5
        while !MealFiles.meals(in: directory).isEmpty, Date.now < deadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertEqual(MealFiles.meals(in: directory), [])
    }
}
