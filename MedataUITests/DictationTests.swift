import XCTest

/// Dictation on the entry sheet (voice section 6, 1.5, 2.5, 9.3). The app hears the text `MEDATA_DICTATION` gives
/// in place of the microphone, one sentence at each listening, and looks food up in the fixed answers of
/// `MEDATA_LOOKUP`. Each test starts as a first launch: developer mode is off, and so is the voice switch.
final class DictationTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    /// A muffin of 47.5 g of carbohydrate, 6.3 g of protein and 20.1 g of fat in 100 g, with a usual serving of
    /// 100 g; two scones to choose from; and the starting quick add `A pint`. Nothing has `zzzz`.
    private static let lookup = """
        [
          { "food": "muffin", "matches": [{ "food": "Muffin", "source": "CoFID 2021", "per100": 47.5, "protein": 6.3, "fat": 20.1, "serving": 100 }] },
          { "food": "scone", "matches": [
            { "food": "Fruit scone", "source": "CoFID 2021", "per100": 52.5, "serving": 80 },
            { "food": "Cheese scone", "source": "CoFID 2021", "per100": 40, "protein": 10, "serving": 80 }
          ] },
          { "food": "pint", "matches": [{ "food": "A pint", "source": "Quick add", "kind": "quickAdd", "per100": 0 }] }
        ]
        """

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    // MARK: The control (6.1)

    @MainActor
    func testTheMicrophoneIsInEveryModeOfANewEntryAndAbsentFromAnEdit() throws {
        let app = launch(hearing: "4 units bolus", seed: "timeline")
        for mode in ["carbohydrate", "insulin", "glucose", "activity"] {
            try open(mode, in: app)
            XCTAssertTrue(app.entryPage.waitForExistence(timeout: 5), mode)
            XCTAssertTrue(app.buttons["EntryDictate"].waitForExistence(timeout: 5), "\(mode) has the microphone")
            app.close(.entry(mode))
        }
        try open("carbohydrate", in: app)
        app.buttons["EnterAmount"].tap()
        XCTAssertTrue(app.entryPage("carbohydrate").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["EntryDictate"].exists, "the amount form has the microphone")
        app.close(.entry("carbohydrate"))

        app.tabBars.buttons["Records"].tap()
        app.descendants(matching: .any).matching(identifier: "RecordRow.insulin").firstMatch.tap()
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["EntryDictate"].exists, "an edit has no microphone")
    }

    @MainActor
    func testWhereThereIsNoDictationTheSheetSaysWhyAndTypingWorks() throws {
        let app = launch(hearing: "none")
        try dictate(from: "glucose", in: app)
        XCTAssertTrue(app.staticTexts["No supported speech language"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["EntryDictate"].exists)
        app.textFields["EntryField.glucose"].tap()
        app.textFields["EntryField.glucose"].typeText("64")
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 6.4 mmol/L")
    }

    // MARK: A dose (6.2, 1.5)

    @MainActor
    func testADoseFillsTheInsulinFormAndWritesNothingUntilItIsSaved() throws {
        let app = launch(hearing: "4 units basal")
        // Said on the carbohydrate mode: the sheet moves to the mode the record belongs to.
        try dictate(from: "carbohydrate", in: app)
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["EntryModeMenu"].label, "Insulin")
        XCTAssertEqual(app.staticTexts["EntryHeard"].label, "4 units basal")
        XCTAssertEqual(app.textFields["EntryField.units"].value as? String, "4")
        XCTAssertTrue(app.segmentedControls["EntryInsulinKind"].buttons["Basal"].isSelected)
        XCTAssertFalse(app.segmentedControls["EntryInsulinKind"].buttons["Bolus"].isSelected)
        XCTAssertEqual(app.staticTexts["EntrySource"].label, "U")
        let save = app.buttons["EntrySave"]
        XCTAssertEqual(save.label, "Save 4 U basal")
        XCTAssertEqual(try AppDatabase(directory: directory).rows(in: "event"), 0, "nothing is written before the save")

        save.tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        let database = try AppDatabase(directory: directory)
        XCTAssertEqual(try database.rows(in: "event"), 1)
        XCTAssertEqual(try database.text("SELECT type || ' ' || value || ' ' || kind || ' ' || mark FROM event"), "insulin 4.0 basal manual")
        XCTAssertEqual(try database.rows(in: "dose_snapshot"), 0, "a dictated dose has no calculation")
    }

    @MainActor
    func testADoseWithNoKindHasNoneSelectedAndCannotBeSavedWithTheSwitchOff() throws {
        let app = launch(hearing: "4 units")
        try dictate(from: "insulin", in: app)
        XCTAssertTrue(app.staticTexts["EntryHeard"].waitForExistence(timeout: 10))
        let kind = app.segmentedControls["EntryInsulinKind"]
        XCTAssertTrue(waitFor { app.textFields["EntryField.units"].value as? String == "4" })
        XCTAssertFalse(kind.buttons["Bolus"].isSelected)
        XCTAssertFalse(kind.buttons["Basal"].isSelected)
        XCTAssertFalse(app.buttons["EntrySave"].isEnabled)

        kind.buttons["Basal"].tap()
        XCTAssertTrue(waitFor { app.buttons["EntrySave"].isEnabled })
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 4 U basal")
        XCTAssertEqual(try AppDatabase(directory: directory).rows(in: "event"), 0)
    }

    @MainActor
    func testADoseWithNoKindIsABolusWithTheSwitchOnAndAKindSaidStillWins() throws {
        let app = launch(hearing: "4 units|6 units basal", bolusWhenNoKind: true)
        try dictate(from: "insulin", in: app)
        XCTAssertTrue(waitFor { app.buttons["EntrySave"].label == "Save 4 U bolus" })
        XCTAssertTrue(app.segmentedControls["EntryInsulinKind"].buttons["Bolus"].isSelected)
        XCTAssertTrue(app.buttons["EntrySave"].isEnabled)

        app.buttons["EntryDictate"].tap()
        XCTAssertTrue(waitFor { app.buttons["EntrySave"].label == "Save 6 U basal" })
        XCTAssertTrue(app.segmentedControls["EntryInsulinKind"].buttons["Basal"].isSelected)
    }

    // MARK: A food (6.3, 6.5, 2.5)

    @MainActor
    func testAFoodShowsItsSourceItsWeightOnTheWheelAndItsFiguresWhichFollowTheWheel() throws {
        let app = launch(hearing: "a muffin")
        try dictate(from: "glucose", in: app)
        XCTAssertTrue(app.entryPage("carbohydrate").waitForExistence(timeout: 10))
        XCTAssertEqual(app.descendants(matching: .any)["SpokenFood"].label, "Muffin, CoFID 2021 · usual serving")
        let wheel = app.pickerWheels.firstMatch
        XCTAssertEqual(wheel.value as? String, "100 g")
        expectFigures(carbs: "48", protein: "6", fat: "20", in: app)
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 48 g")

        wheel.adjust(toPickerWheelValue: "105 g")
        XCTAssertTrue(waitFor { app.textFields["EntryField.carbs"].value as? String == "50" })
        expectFigures(carbs: "50", protein: "7", fat: "21", in: app)
        XCTAssertEqual(app.descendants(matching: .any)["SpokenFood"].label, "Muffin, CoFID 2021", "a weight chosen is not the usual serving")
        XCTAssertEqual(try AppDatabase(directory: directory).rows(in: "event"), 0)

        // An intake just saved can open the insulin mode (dosing 8.6), so the record is waited for and not the close.
        app.buttons["EntrySave"].tap()
        let database = try AppDatabase(directory: directory)
        XCTAssertTrue(waitFor { (try? database.rows(in: "event")) == 1 })
        XCTAssertEqual(try database.text("SELECT type || ' ' || value || ' ' || mark FROM event"), "intake 50.0 manual")
        let detail = "json_extract(detail, '$.spoken') || '|' || json_extract(detail, '$.food') || '|' || json_extract(detail, '$.protein_g') || '|' || json_extract(detail, '$.fat_g')"
        XCTAssertEqual(try database.text("SELECT \(detail) FROM event"), "a muffin|Muffin|7|21")
    }

    @MainActor
    func testFoodsToChooseFromAndAFoodNoSourceHasLeaveTheCarbohydrateEmpty() throws {
        let app = launch(hearing: "a scone|a zzzz")
        try dictate(from: "carbohydrate", in: app)
        XCTAssertTrue(app.entryPage("carbohydrate").waitForExistence(timeout: 10))
        let (fruit, cheese) = (app.buttons["Fruit scone, 80 g: 42 g"], app.buttons["Cheese scone, 80 g: 32 g"])
        XCTAssertTrue(fruit.waitForExistence(timeout: 5))
        XCTAssertTrue(cheese.exists)
        XCTAssertFalse(fruit.isSelected || cheese.isSelected, "none is chosen")
        expectFigures(carbs: "", protein: "", fat: "", in: app)
        XCTAssertFalse(app.buttons["EntrySave"].isEnabled)

        cheese.tap()
        XCTAssertTrue(waitFor { app.textFields["EntryField.carbs"].value as? String == "32" })
        expectFigures(carbs: "32", protein: "8", fat: "", in: app)
        XCTAssertEqual(app.descendants(matching: .any)["SpokenFood"].label, "Cheese scone, CoFID 2021 · usual serving")
        XCTAssertEqual(app.pickerWheels.firstMatch.value as? String, "80 g")

        app.buttons["EntryDictate"].tap()
        XCTAssertTrue(waitFor { app.staticTexts["EntryHeard"].label == "a zzzz" })
        XCTAssertTrue(waitFor { app.descendants(matching: .any)["SpokenFood"].label == "zzzz, No source has it" })
        expectFigures(carbs: "", protein: "", fat: "", in: app)
        XCTAssertFalse(app.buttons["EntrySave"].isEnabled)
        XCTAssertFalse(app.pickerWheels.firstMatch.exists)
    }

    @MainActor
    func testAQuickAddsNameOpensItsValuesAndSavesAnIntakeMarkedQuickAdd() throws {
        let app = launch(hearing: "a pint")
        try dictate(from: "carbohydrate", in: app)
        XCTAssertTrue(app.entryPage("carbohydrate").waitForExistence(timeout: 10))
        XCTAssertEqual(app.descendants(matching: .any)["SpokenFood"].label, "A pint, Quick add")
        XCTAssertEqual(app.textFields["EntryField.carbs"].value as? String, "17")
        XCTAssertEqual(app.textFields["EntryField.alcohol"].value as? String, "2.2")

        app.buttons["EntrySave"].tap()
        let database = try AppDatabase(directory: directory)
        XCTAssertTrue(waitFor { (try? database.rows(in: "event")) == 1 })
        XCTAssertEqual(try database.text("SELECT value || ' ' || mark || ' ' || json_extract(detail, '$.food') FROM event"), "17.0 quick add A pint")
    }

    // MARK: Several records (6.4, 6.5)

    @MainActor
    func testTwoRecordsListInTwoSectionsAndOneTapSavesBoth() throws {
        let app = launch(hearing: "a muffin and 4 units bolus")
        try dictate(from: "carbohydrate", in: app)
        let list = app.collectionViews["EntryPage.spoken"]
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["EntryHeard"].label, "a muffin and 4 units bolus", "the sentence stays at the top")
        XCTAssertEqual(app.descendants(matching: .any)["SpokenFood"].label, "Muffin, CoFID 2021 · usual serving")
        XCTAssertEqual(app.textFields["EntryField.carbs"].value as? String, "48")
        let save = app.buttons["EntrySave"]
        XCTAssertEqual(save.label, "Save 2 records")
        XCTAssertEqual(try AppDatabase(directory: directory).rows(in: "event"), 0)

        list.swipeUp()
        XCTAssertTrue(app.textFields["EntryField.units"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["EntryField.units"].value as? String, "4")
        XCTAssertTrue(app.segmentedControls["EntryInsulinKind"].buttons["Bolus"].isSelected)

        save.tap()
        let database = try AppDatabase(directory: directory)
        XCTAssertTrue(waitFor { (try? database.rows(in: "event")) == 2 })
        XCTAssertEqual(try database.text("SELECT group_concat(type || ' ' || value, ', ') FROM (SELECT * FROM event ORDER BY seq)"), "intake 48.0, insulin 4.0")
        XCTAssertEqual(try database.rows(in: "dose_snapshot"), 0)
    }

    @MainActor
    func testWordsNotUnderstoodAreShownAndSavedAsNothing() throws {
        let app = launch(hearing: "12 and 6.4 glucose|12")
        try dictate(from: "insulin", in: app)
        XCTAssertTrue(app.collectionViews["EntryPage.spoken"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["EntryHeard"].label, "12 and 6.4 glucose")
        XCTAssertTrue(app.staticTexts["SpokenNotUnderstood"].exists)
        XCTAssertEqual(app.textFields["EntryField.glucose"].value as? String, "6.4")
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 1 record")

        app.buttons["EntrySave"].tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        let database = try AppDatabase(directory: directory)
        XCTAssertEqual(try database.rows(in: "reading"), 1)
        XCTAssertEqual(try database.rows(in: "event"), 0)

        // Nothing of the sentence understood: the form is as it was, under the words.
        try dictate(from: "insulin", in: app)
        XCTAssertTrue(waitFor { app.staticTexts["EntryHeard"].label == "12" })
        XCTAssertTrue(app.staticTexts["SpokenNotUnderstood"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.entryPage("insulin").exists)
    }

    // MARK: Helpers

    /// A first launch that hears `sentences`, one at each listening.
    @MainActor
    private func launch(hearing sentences: String, seed: String? = nil, bolusWhenNoKind: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launchEnvironment["MEDATA_DICTATION"] = sentences
        app.launchEnvironment["MEDATA_LOOKUP"] = Self.lookup
        app.launchEnvironment["MEDATA_SEED"] = seed
        app.launchEnvironment["MEDATA_VOICE_SETTINGS"] = bolusWhenNoKind ? #"{"bolusWhenNoKind":true}"# : nil
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func open(_ mode: String, in app: XCUIApplication) throws {
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://entry/\(mode)")))
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5), mode)
    }

    /// Opens the sheet in a mode and taps the microphone. Listening ends by itself, two seconds after the sentence.
    @MainActor
    private func dictate(from mode: String, in app: XCUIApplication) throws {
        try open(mode, in: app)
        XCTAssertTrue(app.buttons["EntryDictate"].waitForExistence(timeout: 5))
        app.buttons["EntryDictate"].tap()
    }

    @MainActor
    private func expectFigures(carbs: String, protein: String, fat: String, in app: XCUIApplication, line: UInt = #line) {
        XCTAssertEqual(app.textFields["EntryField.carbs"].value as? String, carbs, "carbohydrate", line: line)
        XCTAssertEqual(app.textFields["EntryField.protein"].value as? String, protein, "protein", line: line)
        XCTAssertEqual(app.textFields["EntryField.fat"].value as? String, fat, "fat", line: line)
    }

    @MainActor
    private func waitFor(_ holds: () -> Bool) -> Bool {
        for _ in 0..<50 {
            if holds() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return holds()
    }
}
