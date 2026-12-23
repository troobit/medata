import XCTest

/// Meal detail on the stub build (estimation section 11, 7.6, 8.4, 8.8; tasks 20).
final class MealDetailTests: MealTestCase {
    @MainActor
    func testAmountAndPortionCorrectionsAreWrittenAsTheyAreMadeAndChangeTheRecordsRow() throws {
        let app = try launch()
        capture(in: app)
        recordAndOpenDetail(in: app)
        let total = app.staticTexts["MealTotal"]
        let estimated = grams(total.label.replacingOccurrences(of: " carbs", with: ""))
        // A stub meal shows its mark here, and no `estimated` line while nothing differs.
        XCTAssertEqual(app.staticTexts["PlaceholderEstimate"].label, "Placeholder estimate")
        XCTAssertFalse(app.staticTexts["EstimatedTotal"].exists)
        expect(app.staticTexts["CaptureLine"], toMatch: #"^1-VIEW · depth · \d{1,2} \w{3} \d{4}, \d{2}:\d{2}$"#)
        attachScreenshot(of: app, named: "Meal detail")

        app.buttons["FoodStepper.1-Increment"].tap()
        expect(app.staticTexts["EstimatedTotal"], toMatch: "^estimated \(estimated) g$")
        XCTAssertEqual(try database().rows(in: "meal_correction"), 1)
        XCTAssertTrue(app.staticTexts["CorrectedMarker"].exists)

        setGrams("120", row: 1, in: app)
        expect(app.buttons["FoodAmount.1"], toMatch: "^.* · 120 g$")
        XCTAssertEqual(try database().rows(in: "meal_correction"), 2)

        menuItem("½", in: app).tap()
        expect(app.buttons["FoodAmount.1"], toMatch: "^.* · 60 g$")
        XCTAssertEqual(try database().rows(in: "meal_correction"), 3)
        let shown = grams(total.label.replacingOccurrences(of: " carbs", with: ""))

        // The Records row shows the corrected total and the marker with no reload, and the Graph's row the same.
        app.navigationBars.buttons.firstMatch.tap()
        let row = app.descendants(matching: .any)["RecordRow.meal"]
        expect(row, toMatch: "^\(shown) g carbs · ≈ 60 g, corrected, .*$")
        app.tabBars.buttons["Graph"].tap()
        // The Day list shows with the Records series on.
        XCTAssertTrue(app.buttons["GraphSeries.Records"].waitForExistence(timeout: 5))
        app.buttons["GraphSeries.Records"].tap()
        let graphRow = app.descendants(matching: .any)["GraphDayRow.meal"]
        expect(graphRow, toMatch: "^\(shown) g carbs · ≈ 60 g, corrected, .*$")
        graphRow.tap()
        XCTAssertTrue(app.collectionViews["MealDetailPage"].waitForExistence(timeout: 5))
        let half = menuItem("½", in: app)
        XCTAssertTrue(half.isSelected)
        half.tap()
    }

    @MainActor
    func testFoodCorrectionsAreWrittenAndRemoveThenRestoreReturnsTheTotal() throws {
        let app = try launch()
        capture(in: app)
        recordAndOpenDetail(in: app)
        let total = app.staticTexts["MealTotal"]
        let estimated = total.label

        // A change of food from the shortlist.
        app.buttons["FoodRow.1"].tap()
        XCTAssertTrue(app.buttons["Shortlist.1"].waitForExistence(timeout: 5))
        let chosen = app.buttons["Shortlist.1"].label
        app.buttons["Shortlist.1"].tap()
        expectGone(app.collectionViews["ChangeFoodSheet"])
        XCTAssertTrue(app.buttons["FoodRow.1"].label.contains(chosen))
        XCTAssertEqual(try database().text("SELECT kind FROM meal_correction ORDER BY sequence DESC"), "food")

        // `Keep` returns the estimate, and the revert is kept.
        app.buttons["FoodRow.1"].tap()
        XCTAssertTrue(app.collectionViews["ChangeFoodSheet"].waitForExistence(timeout: 5))
        sheetButton("KeepEstimate", in: app).tap()
        expect(total, toMatch: "^\(estimated)$")
        XCTAssertEqual(try database().text("SELECT kind FROM meal_correction ORDER BY sequence DESC"), "keepEstimate")

        // Remove, then restore: the row stays dimmed outside the total, and the total returns.
        app.buttons["FoodRow.1"].swipeLeft()
        XCTAssertTrue(app.buttons["Remove"].waitForExistence(timeout: 5))
        app.buttons["Remove"].tap()
        XCTAssertTrue(app.buttons["FoodRestore.1"].waitForExistence(timeout: 5))
        expectGone(total)
        XCTAssertEqual(try database().text("SELECT kind FROM meal_correction ORDER BY sequence DESC"), "remove")
        app.buttons["FoodRestore.1"].tap()
        expect(total, toMatch: "^\(estimated)$")
        XCTAssertFalse(app.staticTexts["CorrectedMarker"].exists)
        XCTAssertEqual(try database().text("SELECT kind FROM meal_correction ORDER BY sequence DESC"), "restore")

        // An added food follows the estimated rows.
        app.buttons["AddFood"].tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("Chicken")
        XCTAssertTrue(app.buttons["Food.chicken"].waitForExistence(timeout: 5))
        app.buttons["Food.chicken"].tap()
        XCTAssertTrue(app.buttons["FoodRow.2"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["NumberFieldDone"].waitForExistence(timeout: 5))
        app.buttons["NumberFieldDone"].tap()
        XCTAssertGreaterThan(app.buttons["FoodRow.2"].frame.minY, app.buttons["FoodRow.1"].frame.minY)
        XCTAssertEqual(try database().text("SELECT kind FROM meal_correction ORDER BY sequence DESC"), "add")
        XCTAssertEqual(try database().rows(in: "meal_correction"), 5)

        app.navigationBars.buttons.firstMatch.tap()
        expect(app.descendants(matching: .any)["RecordRow.meal"], toMatch: "^.*, corrected, .*$")
    }

    @MainActor
    func testAMealWithNoMaskShowsThePhotoAloneAndOneWithNoPhotoThePlaceholder() throws {
        let app = try launch()
        capture(in: app)
        record(in: app).tap()
        _ = mealRow(in: app)
        let folder = "\(directory)/meals/\(try XCTUnwrap(mealFolders().first))"

        try FileManager.default.removeItem(atPath: "\(folder)/top.mask.png")
        openDetail(in: app)
        expect(app.descendants(matching: .any)["OutlinedPhoto"], value: "outlined none, selected none")
        app.buttons["FoodStepper.1-Increment"].tap()
        XCTAssertTrue(app.staticTexts["EstimatedTotal"].waitForExistence(timeout: 5), "no action is blocked")
        app.navigationBars.buttons.firstMatch.tap()

        try FileManager.default.removeItem(atPath: "\(folder)/top.heic")
        openDetail(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["PhotoPlaceholder"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["OutlinedPhoto"].exists)
        app.buttons["FoodStepper.1-Decrement"].tap()
        expectGone(app.staticTexts["EstimatedTotal"])
    }

    @MainActor
    func testACorrectionWhoseWriteFailsLeavesTheStateUnchangedAndShowsCouldntSaveBeneathTheRow() throws {
        let app = try launch(refusing: "meal_correction")
        capture(in: app)
        recordAndOpenDetail(in: app)
        let amount = app.buttons["FoodAmount.1"].label

        app.buttons["FoodStepper.1-Increment"].tap()
        let failure = app.staticTexts["CouldntSave.1"]
        XCTAssertTrue(failure.waitForExistence(timeout: 5))
        XCTAssertEqual(failure.label, "Couldn't save")
        XCTAssertGreaterThan(failure.frame.minY, app.buttons["FoodRow.1"].frame.minY)
        XCTAssertEqual(app.buttons["FoodAmount.1"].label, amount)
        XCTAssertFalse(app.staticTexts["CorrectedMarker"].exists)
        XCTAssertEqual(try database().rows(in: "meal_correction"), 0)
    }

    @MainActor
    func testAFoodThatCannotBeAddedLeavesTheMealAsItWasAndShowsCouldntSaveBeneathAddAFood() throws {
        let app = try launch(refusing: "meal_correction")
        capture(in: app)
        recordAndOpenDetail(in: app)
        let total = app.staticTexts["MealTotal"].label

        app.buttons["AddFood"].tap()
        XCTAssertTrue(app.collectionViews["AddFoodSheet"].waitForExistence(timeout: 5))
        app.collectionViews["AddFoodSheet"].buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'Food.'")).firstMatch.tap()
        expectGone(app.collectionViews["AddFoodSheet"])
        let failure = app.staticTexts["CouldntSave.add"]
        XCTAssertTrue(failure.waitForExistence(timeout: 5))
        XCTAssertEqual(failure.label, "Couldn't save")
        XCTAssertGreaterThan(failure.frame.minY, app.buttons["AddFood"].frame.minY)
        XCTAssertFalse(app.buttons["FoodRow.2"].exists)
        XCTAssertEqual(app.staticTexts["MealTotal"].label, total)
        XCTAssertEqual(try database().rows(in: "meal_correction"), 0)
    }

    @MainActor
    func testGramsTypedAreWrittenOnLeavingThePageWithNoTapOnDone() throws {
        let app = try launch()
        capture(in: app)
        recordAndOpenDetail(in: app)
        typeGrams("150", row: 1, in: app)
        XCTAssertTrue(app.buttons["NumberFieldDone"].exists, "the editor is still open")

        app.navigationBars.buttons.firstMatch.tap()
        expect(app.descendants(matching: .any)["RecordRow.meal"], toMatch: "^\\d+ g carbs · ≈ 150 g, corrected, .*$")
        XCTAssertEqual(try database().rows(in: "meal_correction"), 1)
        openDetail(in: app)
        expect(app.buttons["FoodAmount.1"], toMatch: "^.* · 150 g$")
    }

    @MainActor
    func testTheGramEditorsOfTheFirstAndTheLastFoodAreClearOfTheNumberPad() throws {
        let app = try launch("plate")
        capture(in: app)
        recordAndOpenDetail(in: app)
        // With four foods the first one's amount opens under the tab bar.
        app.collectionViews["MealDetailPage"].swipeUp()
        app.buttons["FoodAmount.1"].tap()
        expectEditorAboveTheNumberPad(in: app)
        app.buttons["NumberFieldDone"].tap()

        app.buttons["AddFood"].tap()
        XCTAssertTrue(app.collectionViews["AddFoodSheet"].waitForExistence(timeout: 5))
        app.collectionViews["AddFoodSheet"].buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'Food.'")).firstMatch.tap()
        expectGone(app.collectionViews["AddFoodSheet"])
        expectEditorAboveTheNumberPad(in: app)
        type("45", in: app)
        expect(app.buttons["FoodAmount.5"], toMatch: "^(.* · )?45 g$")
    }

    /// 10.1: the system can end the app from here with nothing more said to it.
    @MainActor
    func testGramsTypedAreWrittenWhenTheAppLeavesTheForeground() throws {
        let app = try launch()
        capture(in: app)
        recordAndOpenDetail(in: app)
        typeGrams("250", row: 1, in: app)
        XCTAssertTrue(app.buttons["NumberFieldDone"].exists, "the editor is still open")
        XCTAssertEqual(try database().rows(in: "meal_correction"), 0)

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        let deadline = Date(timeIntervalSinceNow: 5)
        while try database().rows(in: "meal_correction") == 0, Date() < deadline { usleep(200_000) }
        XCTAssertEqual(try database().rows(in: "meal_correction"), 1)

        app.activate()
        expect(app.buttons["FoodAmount.1"], toMatch: "^.* · 250 g$")
        XCTAssertEqual(try database().rows(in: "meal_correction"), 1)
    }

    @MainActor
    func testDeleteRemovesTheMealsDirectoryAndReturnsToTheList() throws {
        let app = try launch()
        capture(in: app)
        recordAndOpenDetail(in: app)
        XCTAssertEqual(mealFolders().count, 1)

        menuItem("Delete", in: app).tap()
        expectGone(app.collectionViews["MealDetailPage"])
        XCTAssertTrue(app.descendants(matching: .any)["RecordsPage"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["RecordRow.meal"].exists)
        XCTAssertEqual(try database().rows(in: "event"), 0)
        XCTAssertEqual(try database().rows(in: "meal"), 0)
        XCTAssertEqual(mealFolders(), [])
    }
}
