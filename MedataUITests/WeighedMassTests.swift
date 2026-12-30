import XCTest

/// The weighed-mass sheet on the stub build, from the review and from meal detail (training section 13).
final class WeighedMassTests: MealTestCase {
    private static let developer = ["-developerMode", "YES"]

    @MainActor
    func testWithDeveloperModeOffNeitherMenuOffersWeighedMass() throws {
        let app = try launch()
        capture(in: app)
        XCTAssertFalse(offersWeighedMass(in: app))
        recordAndOpenDetail(in: app)
        XCTAssertFalse(offersWeighedMass(in: app))
    }

    @MainActor
    func testWeightsEnteredOnTheReviewAreWrittenByRecordAndReplacedFromMealDetail() throws {
        let app = try launch(arguments: Self.developer)
        capture(in: app)
        let estimated = record(in: app).label
        open(in: app)
        XCTAssertFalse(save(in: app).isEnabled, "no food has a mass")
        weigh("white_rice", "150", in: app)
        attachScreenshot(of: app, named: "Weighed mass")
        XCTAssertTrue(save(in: app).isEnabled)
        saveAndClose(in: app)
        XCTAssertEqual(record(in: app).label, estimated, "the weights change nothing of the estimate")
        XCTAssertEqual(try database().rows(in: "weighed_record"), 0, "nothing is written before Record")

        // The sheet opens with what the review holds.
        open(in: app)
        XCTAssertEqual(field("white_rice", in: app).value as? String, "150")
        app.buttons["WeighedMassClose"].tap()
        expectGone(app.collectionViews["WeighedMassSheet"])

        // A change to the food's grams leaves the weights as they were (13.6).
        app.buttons["FoodStepper.1-Increment"].tap()
        recordAndOpenDetail(in: app)
        XCTAssertEqual(try database().rows(in: "weighed_record"), 1)
        XCTAssertEqual(try database().text("SELECT meal FROM weighed_record"), try database().text("SELECT id FROM event"))
        XCTAssertEqual(try stored(), #"[{"carbohydrate":46.65,"food":"white_rice","grams":150}]"#)
        app.buttons["FoodStepper.1-Increment"].tap()
        XCTAssertEqual(try database().rows(in: "meal_correction"), 2)
        XCTAssertEqual(try stored(), #"[{"carbohydrate":46.65,"food":"white_rice","grams":150}]"#)

        // From meal detail a save is written at once, in place of the record.
        open(in: app)
        XCTAssertEqual(field("white_rice", in: app).value as? String, "150")
        weigh("white_rice", "200", in: app)
        saveAndClose(in: app)
        XCTAssertEqual(try stored(), #"[{"carbohydrate":62.2,"food":"white_rice","grams":200}]"#)
        XCTAssertEqual(try database().rows(in: "weighed_record"), 1)
        XCTAssertEqual(try database().rows(in: "meal_correction"), 2)
        open(in: app)
        XCTAssertEqual(field("white_rice", in: app).value as? String, "200")
    }

    /// 13.1, estimation 10.19.
    @MainActor
    func testAFoodOnTwoRowsHasOneFieldMergedOrSplit() throws {
        let app = try launch("plate", arguments: Self.developer)
        capture(in: app)
        app.collectionViews["MealReviewPage"].swipeUp()
        choose("White rice", key: "white_rice", row: 2, in: app)
        for isSplit in [false, true] {
            if isSplit { app.buttons["FoodSplit.1"].tap() }
            open(in: app)
            let fields = app.textFields.matching(NSPredicate(format: "identifier BEGINSWITH 'WeighedFood.'"))
            XCTAssertEqual(fields.allElementsBoundByIndex.map(\.identifier), ["WeighedFood.white_rice", "WeighedFood.milk", "WeighedFood.Unknown food"])
            app.buttons["WeighedMassClose"].tap()
            expectGone(app.collectionViews["WeighedMassSheet"])
        }
    }

    @MainActor
    func testAFoodIsRemovedAndADrinkAndAFoodOutsideTheFoodListAreAdded() throws {
        let app = try launch(arguments: Self.developer)
        capture(in: app)
        recordAndOpenDetail(in: app)
        open(in: app)
        app.collectionViews["WeighedMassSheet"].cells.containing(.textField, identifier: "WeighedFood.white_rice").firstMatch.swipeLeft()
        XCTAssertTrue(app.buttons["Remove"].waitForExistence(timeout: 5))
        app.buttons["Remove"].tap()
        expectGone(field("white_rice", in: app))

        add("Milk", key: "milk", in: app)
        add("naan bread", key: "cofid_11_973", in: app)
        weigh("cofid_11_973", "100", in: app)
        saveAndClose(in: app)
        XCTAssertEqual(try stored(), #"[{"food":"milk"},{"carbohydrate":50.2,"food":"cofid_11_973","grams":100}]"#)
        XCTAssertEqual(try database().text("SELECT CAST(complete AS TEXT) FROM weighed_record"), "0")
        XCTAssertEqual(try database().rows(in: "meal_correction"), 0, "the meal's own foods are as they were")
    }

    @MainActor
    func testRetakeAndDiscardDropTheWeights() throws {
        let app = try launch(arguments: Self.developer)
        capture(in: app)
        open(in: app)
        weigh("white_rice", "150", in: app)
        saveAndClose(in: app)
        menuItem("Retake", in: app).tap()

        capture(in: app)
        open(in: app)
        XCTAssertEqual(field("white_rice", in: app).value as? String, "", "the earlier photo's weights are gone")
        weigh("white_rice", "150", in: app)
        saveAndClose(in: app)
        menuItem("Discard", in: app).tap()
        expectCoverClosed(in: app)
        XCTAssertEqual(try database().rows(in: "event"), 0)
        XCTAssertEqual(try database().rows(in: "weighed_record"), 0)
    }

    /// Grams still being typed in the meal's own gram editor are kept, and weights that cannot be written stay in the sheet.
    @MainActor
    func testOpeningTheSheetKeepsTypedGramsAndAWriteThatFailsKeepsTheSheetOpen() throws {
        let app = try launch(arguments: Self.developer, refusing: "weighed_record")
        capture(in: app)
        recordAndOpenDetail(in: app)
        typeGrams("120", row: 1, in: app)
        open(in: app)
        XCTAssertEqual(try database().rows(in: "meal_correction"), 1)
        weigh("white_rice", "150", in: app)
        save(in: app).tap()

        let failure = app.staticTexts["WeighedMassSave"]
        XCTAssertTrue(failure.waitForExistence(timeout: 5))
        XCTAssertEqual(failure.label, "Couldn't save")
        XCTAssertEqual(field("white_rice", in: app).value as? String, "150")
        XCTAssertTrue(save(in: app).isEnabled)
        XCTAssertEqual(try database().rows(in: "weighed_record"), 0)
        app.buttons["WeighedMassClose"].tap()
        expect(app.buttons["FoodAmount.1"], toMatch: "^.* · 120 g$")
    }

    // MARK: Steps

    /// Opens the page's menu to look for `Weighed mass`, and closes it by choosing the portion in effect.
    @MainActor
    private func offersWeighedMass(in app: XCUIApplication) -> Bool {
        let all = menuItem("All", in: app)
        defer { all.tap() }
        return app.buttons["Weighed mass"].exists
    }

    @MainActor
    private func open(in app: XCUIApplication) {
        menuItem("Weighed mass", in: app).tap()
        XCTAssertTrue(app.collectionViews["WeighedMassSheet"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func field(_ food: String, in app: XCUIApplication) -> XCUIElement {
        app.textFields["WeighedFood.\(food)"]
    }

    @MainActor
    private func save(in app: XCUIApplication) -> XCUIElement {
        app.buttons["WeighedMassSave"]
    }

    @MainActor
    private func saveAndClose(in app: XCUIApplication) {
        save(in: app).tap()
        expectGone(app.collectionViews["WeighedMassSheet"])
    }

    @MainActor
    private func weigh(_ food: String, _ digits: String, in app: XCUIApplication) {
        XCTAssertTrue(field(food, in: app).waitForExistence(timeout: 5))
        field(food, in: app).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        type(digits, in: app)
        XCTAssertEqual(field(food, in: app).value as? String, digits)
    }

    @MainActor
    private func add(_ words: String, key: String, in app: XCUIApplication) {
        app.buttons["WeighedAddFood"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText(words)
        XCTAssertTrue(app.buttons["Food.\(key)"].waitForExistence(timeout: 5))
        app.buttons["Food.\(key)"].tap()
        expectGone(app.collectionViews["AddFoodSheet"])
        XCTAssertTrue(field(key, in: app).waitForExistence(timeout: 5))
    }

    /// The stored record's foods.
    private func stored() throws -> String? {
        try database().text("SELECT foods FROM weighed_record")
    }
}
