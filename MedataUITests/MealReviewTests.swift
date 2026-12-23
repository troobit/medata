import XCTest

/// The meal review on the stub build (estimation 9.1 to 9.9, 10.8, 10.9, 10.13, 10.14). Each test
/// has a data directory of its own. The interaction counts of 9.8 start at the shutter tap that
/// completes the capture; every tap after it is written out in the test.
final class MealReviewTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    // MARK: The jobs of 9.8

    @MainActor
    func testAnUnchangedMealRecordsInTwoTapsAndIsInRecords() throws {
        let app = XCUIApplication.meals(directory: directory)
        app.openCapture()
        app.takeMeal()                                                  // 1
        let total = app.meal("MealTotal")
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        let grams = try XCTUnwrap(total.label.split(separator: " ").first)
        XCTAssertEqual(total.label, "\(grams) g carbs")
        XCTAssertEqual(app.record.label, "Record \(grams) g", "Record names the total")
        let plate = try XCTUnwrap(app.meal("MealMassLine").label.split(separator: " ").dropFirst().first)

        app.recordMeal()                                                // 2
        XCTAssertEqual(app.recordsMealRow().label.hasPrefix("\(grams) g carbs · ≈ \(plate) g"), true)
        let database = try AppDatabase(directory: directory)
        XCTAssertEqual(try database.rows(in: "meal"), 1)
        XCTAssertEqual(try database.rows(in: "meal_correction"), 0)
        XCTAssertEqual(MealFiles.meals(in: directory).count, 1)
    }

    @MainActor
    func testSteppingOneFoodAndRecordingTakesThreeTaps() throws {
        let app = XCUIApplication.meals(directory: directory)
        app.openCapture()
        app.takeMeal()                                                  // 1
        let before = app.record.label
        app.buttons["FoodStepper.1-Increment"].tap()                    // 2
        let after = app.record.label(changedFrom: before)
        XCTAssertNotEqual(after, before, "the total follows the amount")
        XCTAssertTrue(app.meal("FoodCaption.1").label.hasPrefix("estimated "))

        app.recordMeal()                                                // 3
        let database = try AppDatabase(directory: directory)
        XCTAssertEqual(try database.rows(in: "meal_correction"), 1)
        XCTAssertTrue(app.recordsMealRow().label.hasPrefix(String(after.dropFirst("Record ".count)) + " carbs"))
    }

    @MainActor
    func testSettingThePortionAndRecordingTakesFiveTapsAtMost() throws {
        let app = XCUIApplication.meals(directory: directory)
        app.openCapture()
        app.takeMeal()                                                  // 1
        let total = app.meal("MealTotal")
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        let whole = try XCTUnwrap(Int(total.label.split(separator: " ")[0]))

        app.chooseFromMealMenu("½")                                     // 2, 3
        let half = total.label(changedFrom: total.label)
        XCTAssertTrue([whole / 2, (whole + 1) / 2].map { "\($0) g carbs" }.contains(half), "\(half) is half of \(whole) g")

        app.buttons["MealMenu"].tap()
        XCTAssertTrue(app.buttons["½"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["½"].firstMatch.isSelected, "the menu shows the fraction in effect")
        app.closeMenu()

        app.recordMeal()                                                // 4
        XCTAssertTrue(app.recordsMealRow().label.hasPrefix(half))
    }

    // MARK: Leaving the review (9.5, 9.6, 9.9)

    @MainActor
    func testRetakeAndDiscardLeaveNoRowNoFileAndShowNoPrompt() throws {
        let app = XCUIApplication.meals(directory: directory)
        app.openCapture()
        app.takeMeal()
        app.chooseFromMealMenu("Retake")
        XCTAssertTrue(app.buttons["CaptureShutter"].waitForExistence(timeout: 5), "Retake returns to the live camera")
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertFalse(app.mealReview.exists)

        XCTAssertTrue(app.buttons["CaptureShutter"].waitForValue("ready"))
        app.takeMeal()
        app.chooseFromMealMenu("Discard")
        XCTAssertTrue(app.descendants(matching: .any)["CapturePage"].waitForNonExistence(timeout: 5), "Discard closes the cover")
        XCTAssertFalse(app.alerts.firstMatch.exists)

        let database = try AppDatabase(directory: directory)
        XCTAssertEqual(try database.rows(in: "event"), 0)
        XCTAssertEqual(try database.rows(in: "meal"), 0)
        XCTAssertEqual(MealFiles.meals(in: directory), [])
    }

    @MainActor
    func testAWriteThatThrowsKeepsTheReviewOpenWithCouldntSave() throws {
        let app = XCUIApplication.meals(directory: directory, environment: ["MEDATA_REFUSE_WRITES": "meal"])
        app.openCapture()
        app.takeMeal()
        app.record.tap()
        XCTAssertTrue(app.staticTexts["Couldn't save"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.mealReview.exists, "the review stays open")
        XCTAssertTrue(app.record.isEnabled, "Record can be tried again")
        XCTAssertEqual(try AppDatabase(directory: directory).rows(in: "event"), 0)
        XCTAssertEqual(MealFiles.meals(in: directory), [], "the files written before the failure are removed")
    }

    @MainActor
    func testRecordRetakeAndDiscardWorkAfterTheAppLeftTheForeground() throws {
        let app = XCUIApplication.meals(directory: directory)
        app.openCapture()
        app.takeMeal()
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.mealReview.waitForExistence(timeout: 5), "the review is kept")
        app.chooseFromMealMenu("Retake")
        XCTAssertTrue(app.buttons["CaptureShutter"].waitForValue("ready"))

        app.takeMeal()
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.mealReview.waitForExistence(timeout: 5))
        app.chooseFromMealMenu("Discard")
        XCTAssertTrue(app.descendants(matching: .any)["CapturePage"].waitForNonExistence(timeout: 5))

        app.openCapture()
        app.takeMeal()
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.record.waitForExistence(timeout: 5))
        app.recordMeal()
        XCTAssertEqual(try AppDatabase(directory: directory).rows(in: "meal"), 1)
    }

    // MARK: The photo and the rows (9.2 to 9.4, 10.8)

    @MainActor
    func testTappingAnOutlinedAreaSelectsItsFoodAndTappingElsewhereClearsIt() {
        let app = XCUIApplication.meals(directory: directory)
        app.openCapture()
        app.takeMeal()
        let photo = app.meal("MealPhoto")
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        XCTAssertEqual(photo.value as? String, "none selected")

        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(photo.waitForValue("food 1 selected"))
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.04)).tap()
        XCTAssertTrue(photo.waitForValue("none selected"))
    }

    @MainActor
    func testRowsKeepTheirNumberedOrderAfterAChange() {
        let app = XCUIApplication.meals(directory: directory, environment: ["MEDATA_ESTIMATE": "meal=four"])
        app.openCapture()
        app.takeMeal()
        app.mealReview.swipeUp()
        XCTAssertTrue(app.meal("FoodName.4").waitForExistence(timeout: 5))
        XCTAssertEqual(app.foodRowNumbers, [1, 2, 3, 4])
        XCTAssertEqual(app.meal("FoodName.4").label, "4 Unknown food")
        XCTAssertTrue(app.meal("FoodAmount.4").label.hasSuffix(" cm³"), "an unknown food shows its volume")
        XCTAssertFalse(app.buttons["FoodStepper.4-Increment"].exists, "and no amount controls")

        app.buttons["FoodStepper.2-Decrement"].tap()
        app.buttons["FoodStepper.2-Decrement"].tap()
        XCTAssertEqual(app.foodRowNumbers, [1, 2, 3, 4])
    }

    @MainActor
    func testTheStepperStopsAtZeroAndTheGramEditorTakesZeroTo9999() {
        let app = XCUIApplication.meals(directory: directory)
        app.openCapture()
        app.takeMeal()
        let amount = app.buttons["FoodAmount.1"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        let estimated = amount.label

        amount.tap()
        let field = app.textFields["FoodGrams.1"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.keys["1"].waitForExistence(timeout: 5))
        for key in ["1", "2", "3", "4", "5"] {
            app.keyboards.keys[key].tap()
        }
        XCTAssertEqual(field.value as? String, "1234", "a digit beyond 9,999 is refused")
        app.buttons["NumberFieldDone"].tap()
        XCTAssertTrue(amount.wait(for: \.label, toEqual: "≈ 24½ spoons · 1234 g", timeout: 5))
        XCTAssertTrue(app.meal("FoodCaption.1").label.hasPrefix("estimated "), "estimated N g follows a changed amount")
        XCTAssertNotEqual(amount.label, estimated)

        amount.tap()
        XCTAssertTrue(app.keyboards.keys["5"].waitForExistence(timeout: 5))
        app.keyboards.keys["5"].tap()
        app.buttons["NumberFieldDone"].tap()
        XCTAssertTrue(amount.wait(for: \.label, toEqual: "≈ 0 spoons · 5 g", timeout: 5))
        let decrement = app.buttons["FoodStepper.1-Decrement"]
        decrement.tap()
        XCTAssertTrue(amount.wait(for: \.label, toEqual: "≈ 0 spoons · 0 g", timeout: 5), "a step from 5 g stops at zero")
        XCTAssertFalse(decrement.isEnabled, "nothing goes below zero")
    }

    @MainActor
    func testGramsTypedAreRecordedWithNoTapOnDone() throws {
        let app = XCUIApplication.meals(directory: directory)
        app.openCapture()
        app.takeMeal()
        let before = app.record.label
        app.type(grams: "123", inRow: 1)
        let label = app.record.label
        XCTAssertNotEqual(label, before, "Record names the total with the typed grams")
        app.recordMeal()

        XCTAssertTrue(app.recordsMealRow().label.hasPrefix(String(label.dropFirst("Record ".count)) + " carbs"))
        let database = try AppDatabase(directory: directory)
        XCTAssertEqual(try database.rows(in: "meal_correction"), 1, "the typed amount is one correction")
    }

    @MainActor
    func testOpeningAnotherRowsGramEditorKeepsWhatWasTyped() {
        let app = XCUIApplication.meals(directory: directory, environment: ["MEDATA_ESTIMATE": "meal=four"])
        app.openCapture()
        app.takeMeal()
        app.type(grams: "123", inRow: 1)
        app.buttons["FoodAmount.2"].tap()
        XCTAssertTrue(app.textFields["FoodGrams.2"].waitForExistence(timeout: 5), "the second editor opens")
        XCTAssertTrue(app.buttons["FoodAmount.1"].label.hasSuffix("· 123 g"), app.buttons["FoodAmount.1"].label)
        XCTAssertFalse(app.textFields["FoodGrams.1"].exists)
        XCTAssertTrue(app.textFields["FoodGrams.2"].exists, "and stays open")
    }

    // MARK: The total, the mass line and the pill (9.1, 9.5)

    @MainActor
    func testTheMassLineAddsFatWhileTheMealHasAFatTotal() {
        let app = XCUIApplication.meals(directory: directory)
        app.openCapture()
        app.takeMeal()
        let line = app.meal("MealMassLine")
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        XCTAssertNotNil(line.label.range(of: #"^≈ \d+ g on plate · \d+ g fat$"#, options: .regularExpression), line.label)
    }

    @MainActor
    func testWithNoTotalRecordStandsAloneAndTheTotalPillAndMassLineAreAbsent() {
        let app = XCUIApplication.meals(
            directory: directory, environment: ["MEDATA_ESTIMATE": "meal=unknown", "MEDATA_INSULIN_SETTINGS": Self.insulinSettings]
        )
        app.openCapture()
        app.takeMeal()
        XCTAssertEqual(app.record.label, "Record")
        XCTAssertFalse(app.meal("MealTotal").exists)
        XCTAssertFalse(app.meal("MealMassLine").exists)
        XCTAssertFalse(app.buttons["DosePill"].exists)
        XCTAssertTrue(app.meal("FoodAmount.1").label.hasSuffix(" cm³"))

        app.buttons["MealMenu"].tap()
        let quickAdd = app.buttons["Save as quick-add"].firstMatch
        XCTAssertTrue(quickAdd.waitForExistence(timeout: 5))
        XCTAssertFalse(quickAdd.isEnabled, "a preset needs a total")
    }

    @MainActor
    func testSaveAsQuickAddIsFilledWithTheMadeNameAndCreatesThePreset() throws {
        let app = XCUIApplication.meals(directory: directory)
        app.openCapture()
        app.takeMeal()
        let grams = try XCTUnwrap(app.meal("MealTotal").label.split(separator: " ").first)
        app.chooseFromMealMenu("Save as quick-add")
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertEqual(alert.textFields.count, 1, "it asks only for a name")
        XCTAssertEqual(alert.textFields.firstMatch.value as? String, "White rice")
        alert.buttons["Save"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.mealReview.exists, "the review stays open")

        app.chooseFromMealMenu("Discard")
        XCTAssertTrue(app.descendants(matching: .any)["CapturePage"].waitForNonExistence(timeout: 5))
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://entry/carbohydrate")))
        let preset = app.buttons["Preset.White rice"]
        XCTAssertTrue(preset.waitForExistence(timeout: 5))
        XCTAssertTrue(preset.label.contains("\(grams) g"), preset.label)
    }

    // MARK: Layout (9.7)

    @MainActor
    func testWithFourFoodsAndEverySignalTheFirstScreenHoldsThePhotoTotalPillMassLineAndRecord() {
        let app = XCUIApplication.meals(
            directory: directory, environment: ["MEDATA_ESTIMATE": "meal=four", "MEDATA_INSULIN_SETTINGS": Self.insulinSettings]
        )
        app.openCapture()
        app.takeMeal()
        let screen = app.windows.firstMatch.frame
        XCTAssertTrue(app.buttons["DosePill"].waitForExistence(timeout: 10))
        for element in [app.meal("MealPhoto"), app.meal("MealTotal"), app.buttons["DosePill"], app.meal("MealMassLine"), app.record] {
            XCTAssertTrue(element.exists, element.identifier)
            XCTAssertTrue(screen.contains(element.frame), "\(element.identifier) is on the first screen")
            XCTAssertTrue(element.isHittable, element.identifier)
        }

        app.mealReview.swipeUp()
        for signal in ["uncalibrated", "liquidOverEstimate", "liquidNotEstimated", "unknownRegion"] {
            XCTAssertTrue(app.meal("Signal.\(signal)").exists, signal)
        }
        XCTAssertEqual(app.meal("Signal.uncalibrated").label, "Uncalibrated estimate")
        XCTAssertEqual(app.meal("Signal.unknownRegion").label, "Unknown region · not in total")
    }

    /// A ratio of 10.0 g/U all day, so a meal's dose shows.
    private static let insulinSettings = #"{"ratios":{"overnight":100,"breakfast":100,"lunch":100,"dinner":100}}"#
}
