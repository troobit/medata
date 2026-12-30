import XCTest

/// The meal review on the stub build (estimation section 9, 10.8, 10.9, 10.13, 10.14; tasks 18).
final class MealReviewTests: MealTestCase {
    // MARK: The jobs of 9.8, counted from the shutter tap

    @MainActor
    func testAnUnchangedEstimateIsRecordedIn2InteractionsAndIsInRecords() throws {
        let app = try launch()
        capture(in: app) // 1
        // The label follows the total, and the mass line adds the fat total.
        let total = grams(app.staticTexts["MealTotal"].label.replacingOccurrences(of: " carbs", with: ""))
        XCTAssertEqual(record(in: app).label, "Record \(total) g")
        expect(app.staticTexts["MassLine"], toMatch: #"^≈ \d+ g on plate · \d+ g fat$"#)
        XCTAssertFalse(app.staticTexts["PlaceholderEstimate"].exists, "the stub mark shows in meal detail only")
        XCTAssertFalse(app.staticTexts["CorrectedMarker"].exists)
        attachScreenshot(of: app, named: "Meal review")

        record(in: app).tap() // 2
        // The cover closes with no prompt, and the meal is in Records.
        let row = mealRow(in: app)
        XCTAssertTrue(row.label.hasPrefix("\(total) g carbs · ≈ "), row.label)
        XCTAssertEqual(app.alerts.count, 0)
        XCTAssertEqual(try database().rows(in: "meal"), 1)
        XCTAssertEqual(try database().rows(in: "meal_correction"), 0)
        XCTAssertEqual(mealFolders().count, 1)
        XCTAssertEqual(try database().rows(in: "estimation_log"), 0, "developer mode is off")
    }

    /// With developer mode on, the meal's write ties the attempt's estimation-log row to it (training 12.1, 9.5).
    @MainActor
    func testWithDeveloperModeOnRecordingMakesTheAttemptsLogRowTiedToItsMeal() throws {
        let app = try launch(arguments: ["-developerMode", "YES"])
        capture(in: app)
        record(in: app).tap()
        _ = mealRow(in: app)

        XCTAssertEqual(try database().rows(in: "estimation_log"), 1)
        let meal = try XCTUnwrap(try database().text("SELECT id FROM event"))
        XCTAssertEqual(try database().text("SELECT meal FROM estimation_log WHERE attempt = meal"), meal)
        XCTAssertEqual(try database().text("SELECT result || ' ' || path || ' ' || models_bundled FROM estimation_log"), "estimate oneView 0")
        XCTAssertEqual(try database().rows(in: "weighed_record"), 0)
    }

    @MainActor
    func testSteppingOneFoodAndRecordingTakes3Interactions() throws {
        let app = try launch()
        capture(in: app) // 1
        let amount = app.buttons["FoodAmount.1"]
        let before = grams(amount.label)
        XCTAssertFalse(app.buttons["FoodRow.1"].label.contains("estimated"))

        app.buttons["FoodStepper.1-Increment"].tap() // 2
        // White rice steps by one spoon of 50 g, and a changed row shows what was estimated.
        expect(amount, toMatch: "^.* · \(before + 50) g$")
        XCTAssertTrue(app.buttons["FoodRow.1"].label.contains("estimated \(before) g"), app.buttons["FoodRow.1"].label)
        XCTAssertTrue(app.staticTexts["CorrectedMarker"].exists)
        let label = record(in: app).label

        record(in: app).tap() // 3
        XCTAssertTrue(mealRow(in: app).label.hasPrefix("\(grams(label)) g carbs"))
        XCTAssertEqual(try database().text("SELECT kind FROM meal_correction"), "amount")
    }

    /// What follows the total gives way to the dose, which stays whole on one line (dosing 6.8).
    @MainActor
    func testTheDoseKeepsItsSizeBesideACorrectedTotal() throws {
        let app = try launch()
        capture(in: app)
        let pill = app.buttons["DosePill"]
        XCTAssertTrue(pill.waitForExistence(timeout: 5))
        let height = pill.frame.height

        // Up to three figures of carbohydrate and two of insulin.
        for _ in 1...7 {
            app.buttons["FoodStepper.1-Increment"].tap()
            XCTAssertTrue(app.staticTexts["CorrectedMarker"].waitForExistence(timeout: 5))
            XCTAssertEqual(pill.frame.height, height, accuracy: 1, "\(pill.label) beside \(app.staticTexts["MealTotal"].label)")
            XCTAssertLessThanOrEqual(pill.frame.maxX, app.windows.firstMatch.frame.maxX)
        }
        XCTAssertGreaterThanOrEqual(grams(app.staticTexts["MealTotal"].label.replacingOccurrences(of: " carbs", with: "")), 100)
        XCTAssertEqual(pill.label.count, 4, pill.label)
    }

    @MainActor
    func testSettingThePortionAndRecordingTakesNoMoreThan5Interactions() throws {
        let app = try launch()
        capture(in: app) // 1
        let whole = grams(record(in: app).label)
        let amount = grams(app.buttons["FoodAmount.1"].label)

        menuItem("½", in: app).tap() // 2 and 3
        expect(app.buttons["FoodAmount.1"], toMatch: "^.* · \(Int((Double(amount) / 2).rounded())) g$")
        XCTAssertLessThan(grams(record(in: app).label), whole)
        XCTAssertTrue(app.staticTexts["CorrectedMarker"].exists)
        // The menu shows the fraction in effect.
        let half = menuItem("½", in: app)
        XCTAssertTrue(half.isSelected)
        half.tap()

        record(in: app).tap()
        _ = mealRow(in: app)
        XCTAssertTrue(try XCTUnwrap(database().text("SELECT payload FROM meal_correction ORDER BY sequence DESC")).contains("half"))
    }

    // MARK: No total (9.1, 9.5, 10.11, 10.14)

    @MainActor
    func testWithNoTotalTheTotalThePillAndTheMassLineAreAbsentAndTheLabelIsRecord() throws {
        let app = try launch("unknown")
        capture(in: app)
        XCTAssertEqual(record(in: app).label, "Record")
        for absent in ["MealTotal", "MassLine", "CorrectedMarker"] {
            XCTAssertFalse(app.staticTexts[absent].exists, absent)
        }
        XCTAssertFalse(app.buttons["DosePill"].exists)
        // The row shows its volume, with no carbohydrate and no amount controls.
        expect(app.staticTexts["FoodVolume.1"], toMatch: #"^\d+ cm³$"#)
        XCTAssertTrue(app.buttons["FoodRow.1"].label.contains("Unknown food"))
        XCTAssertFalse(app.staticTexts["FoodCarbs.1"].exists)
        XCTAssertFalse(app.buttons["FoodAmount.1"].exists)
        XCTAssertFalse(app.buttons["FoodStepper.1-Increment"].exists)
        XCTAssertEqual(app.staticTexts["SignalRow.unknownRegion"].label, "Unknown region · not in total")
        XCTAssertFalse(menuItem("Save as quick-add", in: app).isEnabled)
    }

    // MARK: Retake, Discard and a write that fails (9.5, 9.6, 10.13)

    @MainActor
    func testRetakeAndDiscardLeaveNoRowAndNoFileAndShowNoPrompt() throws {
        let app = try launch()
        capture(in: app)
        app.buttons["FoodStepper.1-Increment"].tap()
        menuItem("Retake", in: app).tap()
        // The live camera again, with nothing asked.
        XCTAssertEqual(app.alerts.count, 0)
        capture(in: app)
        XCTAssertFalse(app.staticTexts["CorrectedMarker"].exists, "the earlier draft was dropped")

        menuItem("Discard", in: app).tap()
        expectCoverClosed(in: app)
        XCTAssertEqual(app.alerts.count, 0)
        XCTAssertEqual(try database().rows(in: "event"), 0)
        XCTAssertEqual(try database().rows(in: "meal"), 0)
        XCTAssertEqual(mealFolders(), [])
    }

    @MainActor
    func testAWriteThatThrowsKeepsTheReviewOpenWithCouldntSave() throws {
        let app = try launch(refusing: "meal")
        capture(in: app)
        let label = record(in: app).label
        record(in: app).tap()

        let failure = app.staticTexts["MealRecord"]
        XCTAssertTrue(failure.waitForExistence(timeout: 10))
        XCTAssertEqual(failure.label, "Couldn't save")
        XCTAssertTrue(app.collectionViews["MealReviewPage"].exists)
        XCTAssertEqual(record(in: app).label, label)
        XCTAssertTrue(record(in: app).isEnabled)
        XCTAssertEqual(try database().rows(in: "event"), 0)
        XCTAssertEqual(mealFolders(), [], "the files written before the transaction are removed")
    }

    // MARK: The photo and the rows (9.2 to 9.4, 9.7)

    @MainActor
    func testTappingAnOutlinedAreaSelectsItsFoodAndRowsKeepTheirNumberedOrder() throws {
        let app = try launch("plate")
        capture(in: app)
        let photo = app.descendants(matching: .any)["OutlinedPhoto"]
        expect(photo, value: "outlined 1 2 3 4, selected none")

        // The first food's disc is up and to the left of the centre; the photo is 480 by 360.
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.37, dy: 0.5 - 0.13 * 480 / 360)).tap()
        expect(photo, value: "outlined 1 2 3 4, selected 1")
        attachScreenshot(of: app, named: "Selected food")
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.63, dy: 0.5 + 0.13 * 480 / 360)).tap()
        expect(photo, value: "outlined 1 2 3 4, selected 4")
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.05)).tap()
        expect(photo, value: "outlined 1 2 3 4, selected none")

        app.collectionViews["MealReviewPage"].swipeUp()
        app.buttons["FoodStepper.2-Increment"].tap()
        XCTAssertEqual(rows(in: app), ["FoodRow.1", "FoodRow.2", "FoodRow.3", "FoodRow.4"])
    }

    /// 9.3, 9.10: the discs of `plate` are above left (1), above right (2), below left (3) and below right (4).
    @MainActor
    func testTappingEitherPartOfAMergedRowSelectsItAndAfterSplitThePartTappedIsSelected() throws {
        let app = try launch("plate")
        capture(in: app)
        let page = app.collectionViews["MealReviewPage"]
        page.swipeUp()
        choose("White rice", key: "white_rice", row: 2, in: app)
        page.swipeDown()

        let photo = app.descendants(matching: .any)["OutlinedPhoto"]
        func tap(_ x: Double, _ y: Double) {
            photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5 + x * 0.13, dy: 0.5 + y * 0.13 * 480 / 360)).tap()
        }
        expect(photo, value: "outlined 1 3 4, selected none")
        tap(-1, -1)
        expect(photo, value: "outlined 1 3 4, selected 1, 2 parts")
        attachScreenshot(of: app, named: "Selected merged food")
        tap(1, 1)
        expect(photo, value: "outlined 1 3 4, selected 4")
        tap(1, -1)
        expect(photo, value: "outlined 1 3 4, selected 1, 2 parts")

        page.swipeUp()
        app.buttons["FoodSplit.1"].tap()
        XCTAssertTrue(app.buttons["FoodMerge.2"].waitForExistence(timeout: 5))
        page.swipeDown()
        expect(photo, value: "outlined 1 2 3 4, selected 2")
    }

    @MainActor
    func testFourFoodsAndTheirSignalsLeaveThePhotoTheTotalThePillTheMassLineAndRecordOnTheFirstScreen() throws {
        let app = try launch("plate")
        capture(in: app)
        XCTAssertTrue(app.buttons["DosePill"].waitForExistence(timeout: 10))
        let screen = app.windows.firstMatch.frame
        let tabBarTop = screen.maxY
        for element in [
            app.descendants(matching: .any)["OutlinedPhoto"], app.staticTexts["MealTotal"], app.buttons["DosePill"], app.staticTexts["MassLine"],
            record(in: app),
        ] {
            XCTAssertTrue(element.isHittable, "\(element.identifier) shows without scrolling")
            XCTAssertLessThanOrEqual(element.frame.maxY, tabBarTop, element.identifier)
            XCTAssertGreaterThanOrEqual(element.frame.minY, screen.minY, element.identifier)
        }
        attachScreenshot(of: app, named: "Four foods")

        // The signals and the rows come after `Record` in scroll order.
        app.collectionViews["MealReviewPage"].swipeUp()
        for signal in ["liquidOverEstimate", "liquidNotEstimated", "unknownRegion"] {
            XCTAssertTrue(app.staticTexts["SignalRow.\(signal)"].exists, signal)
        }
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'FoodRow.'")).count, 4)
        XCTAssertTrue(app.buttons["AddFood"].exists)
    }

    // MARK: Amounts (10.8)

    @MainActor
    func testTheStepperNeverGoesBelowZeroAndTheGramEditorTakes0To9999() throws {
        let app = try launch()
        capture(in: app)
        let amount = app.buttons["FoodAmount.1"]
        let estimated = grams(amount.label)

        // A fifth digit is not taken.
        setGrams("99999", row: 1, in: app)
        expect(amount, toMatch: "^.* · 9999 g$")
        XCTAssertTrue(app.buttons["FoodRow.1"].label.contains("estimated \(estimated) g"))

        setGrams("20", row: 1, in: app)
        expect(amount, toMatch: "^.* · 20 g$")
        app.buttons["FoodStepper.1-Decrement"].tap()
        expect(amount, toMatch: "^.* · 0 g$")
        app.buttons["FoodStepper.1-Decrement"].tap()
        expect(amount, toMatch: "^.* · 0 g$")
        XCTAssertEqual(app.staticTexts["FoodCarbs.1"].label, "0 g carbs")
    }

    @MainActor
    func testGramsTypedAreRecordedWithNoTapOnDone() throws {
        let app = try launch()
        capture(in: app)
        let estimated = grams(record(in: app).label)

        typeGrams("150", row: 1, in: app)
        XCTAssertTrue(app.buttons["NumberFieldDone"].exists, "the editor is still open")
        expect(app.buttons["FoodAmount.1"], toMatch: "^.* · 150 g$")
        let typed = grams(record(in: app).label)
        XCTAssertNotEqual(typed, estimated)

        record(in: app).tap()
        let row = mealRow(in: app)
        XCTAssertTrue(row.label.hasPrefix("\(typed) g carbs · ≈ 150 g"), row.label)
        XCTAssertEqual(try database().rows(in: "meal_correction"), 1)
    }

    /// The list is not scrolled: the last food whose amount is on the first screen has its editor below the screen.
    @MainActor
    func testTheGramEditorOfTheFoodAtTheBottomOfTheScreenComesIntoViewWithTheNumberPad() throws {
        let app = try launch("plate")
        capture(in: app)
        let screen = app.windows.firstMatch.frame
        let row = try XCTUnwrap((1...3).last { app.buttons["FoodAmount.\($0)"].exists && screen.contains(app.buttons["FoodAmount.\($0)"].frame) })
        attachScreenshot(of: app, named: "Before the tap on row \(row)")
        // A tap on the point, because XCTest scrolls to an element before it taps it.
        app.buttons["FoodAmount.\(row)"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the number pad shows")
        attachScreenshot(of: app, named: "The editor")
        expectEditorAboveTheNumberPad(in: app)
        XCTAssertGreaterThan(app.textFields["GramEditor"].frame.minY, app.buttons["FoodAmount.\(row)"].frame.minY)
        type("45", in: app)
        expect(app.buttons["FoodAmount.\(row)"], toMatch: "^(.* · )?45 g$")
    }

    /// 10.12: the new row is the fifth, at the foot of the list.
    @MainActor
    func testTheGramEditorOfAFoodAddedAfterFourOthersComesIntoViewWithTheNumberPad() throws {
        let app = try launch("plate")
        capture(in: app)
        app.collectionViews["MealReviewPage"].swipeUp()
        app.buttons["AddFood"].tap()
        XCTAssertTrue(app.collectionViews["AddFoodSheet"].waitForExistence(timeout: 5))
        app.collectionViews["AddFoodSheet"].buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'Food.'")).firstMatch.tap()
        expectGone(app.collectionViews["AddFoodSheet"])
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the number pad shows")
        attachScreenshot(of: app, named: "The added food's editor")
        expectEditorAboveTheNumberPad(in: app)
        type("45", in: app)
        expect(app.buttons["FoodAmount.5"], toMatch: "^(.* · )?45 g$")
    }

    @MainActor
    func testOpeningAnotherRowsGramEditorKeepsWhatWasTyped() throws {
        let app = try launch("plate")
        capture(in: app)
        typeGrams("150", row: 1, in: app)

        app.buttons["FoodAmount.2"].tap()
        expect(app.buttons["FoodAmount.1"], toMatch: "^.* · 150 g$")
        XCTAssertEqual(app.textFields.matching(identifier: "GramEditor").count, 1)
        // The editor that is open is the second row's.
        type("45", in: app)
        expect(app.buttons["FoodAmount.2"], toMatch: "^(.* · )?45 g$")
        expect(app.buttons["FoodAmount.1"], toMatch: "^.* · 150 g$")
    }

    // MARK: Save as quick-add (10.14)

    @MainActor
    func testSaveAsQuickAddIsFilledWithTheMadeNameAndCreatesThePreset() throws {
        let app = try launch("plate")
        capture(in: app)
        let total = grams(record(in: app).label)
        menuItem("Save as quick-add", in: app).tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "White rice + Chicken +2")
        app.alerts.buttons["Save"].tap()

        menuItem("Discard", in: app).tap()
        expectCoverClosed(in: app)
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://entry/carbohydrate")))
        let preset = app.buttons["Preset.White rice + Chicken +2"]
        XCTAssertTrue(preset.waitForExistence(timeout: 10))
        XCTAssertTrue(preset.label.contains("\(total) g"), preset.label)
    }

    @MainActor
    func testAQuickAddNameIsOneToFortyCharacters() throws {
        let app = try launch()
        capture(in: app)
        menuItem("Save as quick-add", in: app).tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        let save = app.alerts.buttons["Save"]
        XCTAssertTrue(save.isEnabled)
        let delete = XCUIKeyboardKey.delete.rawValue

        name.typeText(String(repeating: delete, count: "White rice".count))
        XCTAssertFalse(save.isEnabled, "an empty name")
        let forty = String(repeating: "1234567890", count: 4)
        name.typeText(forty + "1")
        XCTAssertEqual(name.value as? String, forty + "1")
        XCTAssertFalse(save.isEnabled, "41 characters")
        name.typeText(delete)
        XCTAssertTrue(save.isEnabled, "40 characters")
        save.tap()

        menuItem("Discard", in: app).tap()
        expectCoverClosed(in: app)
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://entry/carbohydrate")))
        XCTAssertTrue(app.buttons["Preset.\(forty)"].waitForExistence(timeout: 10))
    }

    // MARK: The camera paused (9.9)

    @MainActor
    func testRecordRetakeAndDiscardWorkAfterTheAppLeftTheForegroundDuringTheReview() throws {
        let app = try launch()
        capture(in: app)
        leaveAndReturn(to: app)
        menuItem("Retake", in: app).tap()

        capture(in: app)
        leaveAndReturn(to: app)
        menuItem("Discard", in: app).tap()
        expectCoverClosed(in: app)
        XCTAssertEqual(try database().rows(in: "meal"), 0)

        try openCapture(in: app)
        capture(in: app)
        leaveAndReturn(to: app)
        record(in: app).tap()
        _ = mealRow(in: app)
        XCTAssertEqual(try database().rows(in: "meal"), 1)
    }

    /// The camera pauses as the app leaves the foreground; the review stays as it was.
    @MainActor
    private func leaveAndReturn(to app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        app.activate()
        XCTAssertTrue(app.collectionViews["MealReviewPage"].waitForExistence(timeout: 10))
    }
}
