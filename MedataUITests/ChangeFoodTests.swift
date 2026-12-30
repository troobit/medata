import XCTest

/// The change-food sheet and `Add a food` on the review (estimation 10.2 to 10.7, 10.10 to 10.12; tasks 19).
final class ChangeFoodTests: MealTestCase {
    @MainActor
    func testChangingOneFoodFromTheShortlistAndRecordingTakes4Interactions() throws {
        let app = try launch()
        capture(in: app) // 1
        app.buttons["FoodRow.1"].tap() // 2
        let sheet = app.collectionViews["ChangeFoodSheet"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(sheet.staticTexts["Suggested"].exists)
        XCTAssertTrue(sheet.staticTexts["All foods"].exists)
        XCTAssertTrue(app.searchFields.firstMatch.exists)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'Shortlist.'")).count, 5)
        attachScreenshot(of: app, named: "Change food")
        let chosen = app.buttons["Shortlist.1"].label

        app.buttons["Shortlist.1"].tap() // 3
        // Choosing a shortlist entry closes the sheet.
        expectGone(sheet)
        XCTAssertTrue(app.buttons["FoodRow.1"].label.contains(chosen))
        XCTAssertTrue(app.staticTexts["CorrectedMarker"].exists)

        record(in: app).tap() // 4
        XCTAssertTrue(mealRow(in: app).label.contains("corrected"))
        // The correction keeps the chosen food's position and the shortlist's heading (10.6).
        let payload = try XCTUnwrap(database().text("SELECT payload FROM meal_correction WHERE kind = 'food'"))
        XCTAssertTrue(payload.contains(#""position":1"#), payload)
        XCTAssertTrue(payload.contains("suggested"), payload)
    }

    /// 10.3: the actions can be reached without passing some 2,000 foods.
    @MainActor
    func testTheActionsAreBelowTheShortlistAndAboveAllFoods() throws {
        let app = try launch()
        capture(in: app)
        choose("Cereal", key: "cereal", row: 1, in: app)
        app.buttons["FoodRow.1"].tap()
        let sheet = app.collectionViews["ChangeFoodSheet"]
        XCTAssertTrue(sheet.buttons["Shortlist.1"].waitForExistence(timeout: 5))
        let shortlist = sheet.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'Shortlist.'"))
        let ordered = [
            shortlist.element(boundBy: shortlist.count - 1), sheet.buttons["NotInDatabase"], sheet.buttons["KeepEstimate"],
            sheet.buttons["RemoveFood"], sheet.staticTexts["All foods"],
            sheet.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'Food.'")).firstMatch,
        ]
        for (above, below) in zip(ordered, ordered.dropFirst()) {
            XCTAssertLessThanOrEqual(above.frame.maxY, below.frame.minY, "\(above) is above \(below)")
        }
        attachScreenshot(of: app, named: "Change food, changed")
    }

    /// 10.5: a food outside the food list, found by its words in another order.
    @MainActor
    func testAFurtherFoodIsFoundByItsWordsAndGivesTheRowItsNameAndCarbohydrate() throws {
        let app = try launch()
        capture(in: app)
        let before = app.staticTexts["FoodCarbs.1"].label
        app.buttons["FoodRow.1"].tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("naan bread")
        XCTAssertTrue(app.buttons["Food.cofid_11_973"].waitForExistence(timeout: 5))
        app.buttons["Food.cofid_11_973"].tap()
        expectGone(app.collectionViews["ChangeFoodSheet"])
        XCTAssertTrue(app.buttons["FoodRow.1"].label.contains("Bread, naan, retail"))
        XCTAssertNotEqual(app.staticTexts["FoodCarbs.1"].label, before)
    }

    /// 10.3: what is found is in sight while typing. XCTest scrolls to a button before it taps it, so the
    /// food's place is compared with the keyboard's and the tap is made at a point of the screen.
    @MainActor
    func testWhileSearchingTheFoodsFoundAreAboveTheKeyboardAndClearingBringsTheOtherSectionsBack() throws {
        let app = try launch()
        capture(in: app)
        choose("Cereal", key: "cereal", row: 1, in: app)
        app.buttons["FoodRow.1"].tap()
        let sheet = app.collectionViews["ChangeFoodSheet"]
        let hidden = ["Shortlist.1", "KeepEstimate", "RemoveFood"].map { sheet.buttons[$0] }
        for button in hidden { XCTAssertTrue(button.waitForExistence(timeout: 5), "\(button) before a word is typed") }

        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("naan")
        let first = sheet.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'Food.'")).firstMatch
        expect(first, toMatch: "(?i).*naan.*")
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.exists)
        XCTAssertLessThan(first.frame.maxY, keyboard.frame.minY, "the first food found is above the keyboard")
        XCTAssertLessThanOrEqual(sheet.buttons["NotInDatabase"].frame.maxY, first.frame.minY)
        attachScreenshot(of: app, named: "Change food, searching")
        for button in hidden { expectGone(button) }

        search.buttons["Clear text"].tap()
        for button in hidden { XCTAssertTrue(button.waitForExistence(timeout: 5), "\(button) once the search is cleared") }

        search.typeText("naan")
        for button in hidden { expectGone(button) }
        XCTAssertTrue(keyboard.exists)
        let name = first.label
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        expectGone(sheet)
        XCTAssertTrue(app.buttons["FoodRow.1"].label.contains(name), app.buttons["FoodRow.1"].label)
    }

    @MainActor
    func testAFoodFromAllFoodsIsKeptAsSuchOffersKeepAndHeadsTheNextShortlist() throws {
        let app = try launch()
        capture(in: app)
        let estimated = grams(app.buttons["FoodAmount.1"].label)
        choose("Cereal", key: "cereal", row: 1, in: app)
        XCTAssertTrue(app.buttons["FoodRow.1"].label.contains("Cereal"))
        // The amount is worked out again from the measured volume with the chosen food's density.
        XCTAssertNotEqual(grams(app.buttons["FoodAmount.1"].label), estimated)

        // A changed row offers `Keep <estimated name>`, which restores the estimate.
        app.buttons["FoodRow.1"].tap()
        XCTAssertTrue(app.collectionViews["ChangeFoodSheet"].waitForExistence(timeout: 5))
        let keep = sheetButton("KeepEstimate", in: app)
        XCTAssertEqual(keep.label, "Keep White rice")
        keep.tap()
        expectGone(app.collectionViews["ChangeFoodSheet"])
        XCTAssertTrue(app.buttons["FoodRow.1"].label.contains("White rice"))
        XCTAssertEqual(grams(app.buttons["FoodAmount.1"].label), estimated)
        XCTAssertFalse(app.staticTexts["CorrectedMarker"].exists)

        choose("Cereal", key: "cereal", row: 1, in: app)
        record(in: app).tap()
        _ = mealRow(in: app)
        let payload = try XCTUnwrap(database().text("SELECT payload FROM meal_correction WHERE kind = 'food' ORDER BY sequence DESC"))
        XCTAssertTrue(payload.contains("allFoods"), payload)
        XCTAssertEqual(try database().rows(in: "meal_correction"), 3, "the revert is kept beside the two changes")

        // The food chosen for rice in a recorded meal comes first in the next shortlist.
        try openCapture(in: app)
        capture(in: app)
        app.buttons["FoodRow.1"].tap()
        XCTAssertTrue(app.buttons["Shortlist.1"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["Shortlist.1"].label, "Cereal")
        XCTAssertTrue(app.collectionViews["ChangeFoodSheet"].staticTexts["Suggested"].exists)
    }

    @MainActor
    func testNotInTheDatabaseNamesTheFoodWithTheTypedTextAndLeavesItsAmountAndCarbohydrate() throws {
        let app = try launch()
        capture(in: app)
        let (amount, carbs) = (app.buttons["FoodAmount.1"].label, app.staticTexts["FoodCarbs.1"].label)

        app.buttons["FoodRow.1"].tap()
        XCTAssertTrue(app.buttons["RemoveFood"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["KeepEstimate"].exists, "nothing was changed yet")
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("Paella")
        // No food matches: `Not in the database` is all that is left.
        XCTAssertTrue(app.buttons["NotInDatabase"].waitForExistence(timeout: 5))
        app.buttons["NotInDatabase"].tap()

        expectGone(app.collectionViews["ChangeFoodSheet"])
        XCTAssertTrue(app.buttons["FoodRow.1"].label.contains("Paella"))
        XCTAssertEqual(app.buttons["FoodAmount.1"].label, amount)
        XCTAssertEqual(app.staticTexts["FoodCarbs.1"].label, carbs)
    }

    @MainActor
    func testARemovedFoodStaysDimmedOutsideTheTotalAndRestoreReturnsIt() throws {
        let app = try launch("plate")
        capture(in: app)
        let whole = record(in: app).label
        app.collectionViews["MealReviewPage"].swipeUp()

        // A swipe reveals `Remove`.
        app.buttons["FoodRow.1"].swipeLeft()
        XCTAssertTrue(app.buttons["Remove"].waitForExistence(timeout: 5))
        app.buttons["Remove"].tap()
        XCTAssertTrue(app.buttons["FoodRestore.1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["FoodRow.1"].exists, "the row stays")
        XCTAssertFalse(app.buttons["FoodAmount.1"].exists)
        app.collectionViews["MealReviewPage"].swipeDown()
        XCTAssertLessThan(grams(record(in: app).label), grams(whole))
        expect(app.descendants(matching: .any)["OutlinedPhoto"], value: "outlined 1 2 3 4, selected none")

        app.collectionViews["MealReviewPage"].swipeUp()
        app.buttons["FoodRestore.1"].tap()
        XCTAssertTrue(app.buttons["FoodAmount.1"].waitForExistence(timeout: 5))

        // `Remove` is also in the sheet.
        app.buttons["FoodRow.2"].tap()
        XCTAssertTrue(app.collectionViews["ChangeFoodSheet"].waitForExistence(timeout: 5))
        sheetButton("RemoveFood", in: app).tap()
        XCTAssertTrue(app.buttons["FoodRestore.2"].waitForExistence(timeout: 5))
        app.buttons["FoodRestore.2"].tap()
        expectGone(app.buttons["FoodRestore.2"])
        app.collectionViews["MealReviewPage"].swipeDown()
        XCTAssertEqual(record(in: app).label, whole)
    }

    @MainActor
    func testTheUnknownFoodRowListsBothKindsAndTakesAnAmountOnceAFoodIsChosen() throws {
        let app = try launch("unknown")
        capture(in: app)
        XCTAssertTrue(app.staticTexts["FoodVolume.1"].exists)

        app.buttons["FoodRow.1"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Pasta")
        XCTAssertTrue(app.buttons["Food.pasta"].waitForExistence(timeout: 5))
        search.buttons["Clear text"].tap()
        search.typeText("Milk")
        XCTAssertTrue(app.buttons["Food.milk"].waitForExistence(timeout: 5))
        app.buttons["Food.milk"].tap()

        expectGone(app.collectionViews["ChangeFoodSheet"])
        XCTAssertTrue(app.buttons["FoodRow.1"].label.contains("Milk"))
        XCTAssertTrue(app.buttons["FoodAmount.1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["FoodCarbs.1"].exists)
        XCTAssertTrue(app.staticTexts["MealTotal"].exists)
        XCTAssertFalse(app.staticTexts["SignalRow.unknownRegion"].exists)
    }

    @MainActor
    func testAddAFoodListsTheSolidFoodsAndAddsARowCaptionedAddedWithTheGramEditorOpen() throws {
        let app = try launch()
        capture(in: app)
        let before = grams(record(in: app).label)
        app.buttons["AddFood"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Milk")
        XCTAssertFalse(app.buttons["Food.milk"].exists, "liquids are not offered")
        search.buttons["Clear text"].tap()
        search.typeText("Cereal")
        XCTAssertTrue(app.buttons["Food.cereal"].waitForExistence(timeout: 5))
        app.buttons["Food.cereal"].tap()

        expectGone(app.collectionViews["AddFoodSheet"])
        XCTAssertTrue(app.buttons["FoodRow.2"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["FoodRow.2"].label.contains("Cereal"))
        XCTAssertTrue(app.buttons["FoodRow.2"].label.contains("added"))
        // The gram editor is open on the new row.
        XCTAssertTrue(app.descendants(matching: .any)["GramEditor"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        type("45", in: app)
        app.buttons["NumberFieldDone"].tap()
        expect(app.buttons["FoodAmount.2"], toMatch: "^.* 45 g$|^45 g$")
        XCTAssertGreaterThan(grams(record(in: app).label), before)
    }

    /// 10.15 to 10.18, on the review of four foods.
    @MainActor
    func testTwoRowsOfOneFoodMergeWithTheirSumAndSplitAndMergeTakeThemApartAndJoinThem() throws {
        let app = try launch("plate")
        capture(in: app)
        app.collectionViews["MealReviewPage"].swipeUp()
        let rice = grams(app.buttons["FoodAmount.1"].label)

        app.buttons["FoodRow.2"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("White rice")
        let food = app.buttons["Food.white_rice"]
        expect(food, value: "Merges with row 1")
        XCTAssertEqual(food.label, "White rice")
        food.tap()
        expectGone(app.collectionViews["ChangeFoodSheet"])

        expectGone(app.buttons["FoodRow.2"])
        XCTAssertEqual(rows(in: app), ["FoodRow.1", "FoodRow.3", "FoodRow.4"])
        XCTAssertTrue(app.buttons["FoodRow.1"].isHittable, "the merged row is still on the screen")
        expect(app.buttons["FoodRow.1"], toMatch: "(?s).*White rice.*2 merged.*")
        let sum = grams(app.buttons["FoodAmount.1"].label)
        XCTAssertGreaterThan(sum, rice)

        app.buttons["FoodSplit.1"].tap()
        XCTAssertTrue(app.buttons["FoodRow.2"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["FoodSplit.1"].exists)
        XCTAssertEqual(grams(app.buttons["FoodAmount.1"].label), rice)
        // Each amount is rounded by itself.
        XCTAssertEqual(rice + grams(app.buttons["FoodAmount.2"].label), sum, accuracy: 1)
        app.buttons["FoodMerge.2"].tap()
        expectGone(app.buttons["FoodRow.2"])
        XCTAssertEqual(grams(app.buttons["FoodAmount.1"].label), sum)

        app.buttons["FoodRow.1"].swipeLeft()
        XCTAssertTrue(app.buttons["Remove"].waitForExistence(timeout: 5))
        app.buttons["Remove"].tap()
        XCTAssertTrue(app.buttons["FoodRestore.1"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["FoodRow.2"].exists)
        app.buttons["FoodRestore.1"].tap()
        XCTAssertTrue(app.buttons["FoodSplit.1"].waitForExistence(timeout: 5))
        XCTAssertEqual(grams(app.buttons["FoodAmount.1"].label), sum)
    }

    /// 10.16: the food to go back to can be one the meal now has on another row.
    @MainActor
    func testKeepSaysWhichRowItWouldMergeWith() throws {
        let app = try launch("plate")
        capture(in: app)
        app.collectionViews["MealReviewPage"].swipeUp()
        choose("Cereal", key: "cereal", row: 2, in: app)
        choose("Chicken", key: "chicken", row: 1, in: app)
        app.buttons["FoodRow.2"].tap()
        let keep = sheetButton("KeepEstimate", in: app)
        XCTAssertEqual(keep.label, "Keep Chicken")
        expect(keep, value: "Merges with row 1")
        keep.tap()
        expect(app.buttons["FoodRow.1"], toMatch: "(?s).*Chicken.*2 merged.*")
    }

    /// 10.12: the editor opens on the row the food joined, with the whole amount.
    @MainActor
    func testAddingAFoodTheMealHasOpensTheGramEditorOnTheMergedRow() throws {
        let app = try launch("plate")
        capture(in: app)
        app.collectionViews["MealReviewPage"].swipeUp()
        let before = grams(app.buttons["FoodAmount.1"].label)
        app.buttons["AddFood"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("White rice")
        expect(app.buttons["Food.white_rice"], value: "Merges with row 1")
        app.buttons["Food.white_rice"].tap()

        expectGone(app.collectionViews["AddFoodSheet"])
        expectEditorAboveTheNumberPad(in: app)
        XCTAssertFalse(app.buttons["FoodRow.5"].exists)
        // One serving of rice is 50 g.
        let whole = grams(app.buttons["FoodAmount.1"].label)
        XCTAssertEqual(whole, before + 50, accuracy: 1)
        XCTAssertEqual(app.textFields["GramEditor"].value as? String, "\(whole)")
        XCTAssertLessThan(app.buttons["FoodAmount.1"].frame.minY, app.textFields["GramEditor"].frame.minY)
        XCTAssertLessThan(app.textFields["GramEditor"].frame.minY, app.buttons["FoodAmount.2"].frame.minY)
        type("200", in: app)
        app.buttons["NumberFieldDone"].tap()
        expect(app.buttons["FoodAmount.1"], toMatch: "^.* · 200 g$")
    }

    /// At the standard text size, beside the amount and on a merged row too.
    @MainActor
    func testARowsCarbohydrateIsOnOneLine() throws {
        let app = try launch("plate")
        capture(in: app)
        app.collectionViews["MealReviewPage"].swipeUp()
        choose("White rice", key: "white_rice", row: 2, in: app)
        XCTAssertTrue(app.buttons["FoodSplit.1"].waitForExistence(timeout: 5))
        for row in [1, 3] {
            let carbohydrate = app.staticTexts["FoodCarbs.\(row)"]
            XCTAssertTrue(carbohydrate.exists, "row \(row)")
            // Two lines of the caption's type are over 30 points high.
            XCTAssertLessThan(carbohydrate.frame.height, 25, "row \(row): \(carbohydrate.label)")
        }
    }
}
