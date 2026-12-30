import XCTest

/// Dictating on the entry sheet, with developer mode off (voice section 6, 1.5, 2.5, 9.3). The words come
/// from `MEDATA_DICTATION` and the foods from `MEDATA_LOOKUP`; listening ends by itself after its pause.
final class DictationTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"
    private let foods = """
        [{ "for": "muffin", "food": "Muffin", "carbs": 48, "protein": 6, "fat": 13, "grams": 100 },
         { "for": "scone", "food": "Plain scone", "carbs": 50, "grams": 60 },
         { "for": "scone", "food": "Fruit scone", "carbs": 55, "grams": 100 },
         { "for": "milk", "food": "Milk", "carbs": 5, "protein": 3 },
         { "for": "pint", "food": "A pint", "carbs": 17, "kind": "quickAdd" }]
        """

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    // MARK: The control

    @MainActor
    func testTheMicrophoneIsInEveryModeAndNotInAnEdit() throws {
        let app = try launch("", mode: "insulin", seed: "timeline")
        XCTAssertFalse(app.buttons["NoteAffordance"].exists, "developer mode is off")
        for (title, mode) in [("Glucose", "glucose"), ("Activity", "activity"), ("Carbohydrate", "intake"), ("Insulin", "insulin")] {
            app.buttons["EntryModeMenu"].tap()
            app.buttons.matching(NSPredicate(format: "label == %@ AND NOT identifier BEGINSWITH 'HomeEntry.'", title)).firstMatch.tap()
            XCTAssertTrue(app.entryPage(mode).waitForExistence(timeout: 5), title)
            XCTAssertTrue(app.buttons["DictateControl"].isHittable, title)
            if mode == "intake" {
                attach(app, "The preset list")
                app.buttons["EnterAmount"].tap()
                XCTAssertTrue(app.entryPage("carbohydrate").waitForExistence(timeout: 5))
                XCTAssertTrue(app.buttons["DictateControl"].isHittable)
            }
        }
        app.close(.entry("insulin"))

        app.tabBars.buttons["Records"].tap()
        let dose = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '12 U'")).firstMatch
        XCTAssertTrue(dose.waitForExistence(timeout: 5))
        dose.tap()
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["DictateControl"].exists)
    }

    /// The simulator transcribes no language, as a phone without English would not.
    @MainActor
    func testWhereThereIsNoDictationTheControlSaysWhyAndTypingWorks() throws {
        XCUIApplication().resetAuthorizationStatus(for: .microphone)
        let app = try launch(nil, mode: "glucose")
        app.buttons["DictateControl"].tap()
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for asked in ["microphone", "speech recognition"] {
            let alert = system.alerts.matching(NSPredicate(format: "label CONTAINS %@", asked)).firstMatch
            if alert.waitForExistence(timeout: 5) { alert.buttons["Allow"].firstMatch.tap() }
        }
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        attach(app, "No dictation")
        alert.buttons["OK"].tap()
        app.textFields["EntryField.glucose"].tap()
        app.keyboards.keys["6"].tap()
        app.keyboards.keys["4"].tap()
        XCTAssertTrue(app.buttons["DictateControl"].exists)
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 6.4 mmol/L")
    }

    // MARK: Doses

    @MainActor
    func testADoseFillsTheInsulinFormAndIsWrittenByItsSave() throws {
        let app = try launch("4 units bolus", mode: "carbohydrate")
        app.buttons["DictateControl"].tap()
        XCTAssertTrue(app.staticTexts["SpokenSentence"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["DictateControl"].label, "Stop")
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["SpokenSentence"].label, "“4 units bolus”")
        XCTAssertEqual(app.buttons["EntryModeMenu"].label, "Insulin")
        XCTAssertEqual(app.textFields["EntryField.units"].value as? String, "4")
        XCTAssertTrue(app.buttons["Bolus"].isSelected)
        XCTAssertEqual(app.staticTexts["EntrySource"].label, "U")
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 4 U bolus")
        attach(app, "A dose")
        let database = try AppDatabase(directory: directory)
        XCTAssertEqual(try database.rows(in: "event"), 0)

        app.buttons["EntrySave"].tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try database.text("SELECT group_concat(type || ' ' || CAST(value AS INTEGER) || ' ' || kind) FROM event"), "insulin 4 bolus")
        XCTAssertEqual(try database.rows(in: "dose_snapshot"), 0)
    }

    @MainActor
    func testAKindNotSaidIsLeftToChooseUnlessTheSwitchIsOn() throws {
        var app = try launch("4 units", mode: "carbohydrate")
        app.buttons["DictateControl"].tap()
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields["EntryField.units"].value as? String, "4")
        XCTAssertFalse(app.buttons["Bolus"].isSelected)
        XCTAssertFalse(app.buttons["Basal"].isSelected)
        XCTAssertFalse(app.buttons["EntrySave"].isEnabled)
        attach(app, "No kind said")
        app.buttons["Basal"].tap()
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 4 U basal")

        app = try launch("4 units", mode: "carbohydrate", bolusWhenNoKind: true)
        app.buttons["DictateControl"].tap()
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Bolus"].isSelected)
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 4 U bolus")
    }

    // MARK: Foods

    @MainActor
    func testAFoodsFiguresFollowItsWheelAndAreSavedWithItsWords() throws {
        let app = try launch("a muffin", mode: "insulin")
        app.buttons["DictateControl"].tap()
        XCTAssertTrue(app.entryPage("carbohydrate").waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["SpokenFood"].label, "Muffin")
        XCTAssertEqual(app.staticTexts["SpokenFoodSource"].label, "CoFID 2021 · usual serving")
        expectAmounts("48", "6", "13", in: app)
        attach(app, "A food")
        let wheel = app.pickerWheels.firstMatch
        XCTAssertEqual(wheel.value as? String, "100 g")
        wheel.adjust(toPickerWheelValue: "50 g")
        XCTAssertTrue(app.buttons["Save 24 g"].waitForExistence(timeout: 5))
        expectAmounts("24", "3", "7", in: app)
        XCTAssertEqual(app.staticTexts["SpokenFoodSource"].label, "CoFID 2021", "the amount is now the user's")

        app.buttons["EntrySave"].tap()
        XCTAssertTrue(app.entryPage("carbohydrate").waitForNonExistence(timeout: 5))
        let database = try AppDatabase(directory: directory)
        let columns = ["CAST(value AS INTEGER)", "mark"] + ["spoken", "food", "protein_g", "fat_g"].map { "json_extract(detail, '$.\($0)')" }
        XCTAssertEqual(try database.text("SELECT concat_ws('|', \(columns.joined(separator: ", "))) FROM event"), "24|manual|a muffin|Muffin|3|7")
    }

    @MainActor
    func testSeveralFoodsAreShownWithNoneChosen() throws {
        let app = try launch("a scone", mode: "insulin")
        app.buttons["DictateControl"].tap()
        XCTAssertTrue(app.entryPage("carbohydrate").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Plain scone, 60 g: 30 g"].exists)
        expectAmounts("", "", "", in: app)
        XCTAssertFalse(app.buttons["EntrySave"].isEnabled)
        XCTAssertFalse(app.staticTexts["SpokenFood"].exists)
        attach(app, "Which one")
        app.buttons["Fruit scone, 100 g: 55 g"].tap()
        XCTAssertTrue(app.buttons["Save 55 g"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["SpokenFood"].label, "Fruit scone")
        app.buttons["Plain scone, 60 g: 30 g"].tap()
        XCTAssertTrue(app.buttons["Save 30 g"].waitForExistence(timeout: 5), "another can still be chosen")
    }

    @MainActor
    func testAFoodWithNoAmountWaitsForItsWheel() throws {
        let app = try launch("a glass of milk", mode: "insulin")
        app.buttons["DictateControl"].tap()
        XCTAssertTrue(app.entryPage("carbohydrate").waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["SpokenFoodSource"].label, "CoFID 2021 · 5 g per 100 g")
        XCTAssertEqual(app.pickerWheels.firstMatch.value as? String, "–")
        expectAmounts("", "", "", in: app)
        XCTAssertFalse(app.buttons["EntrySave"].isEnabled)
        attach(app, "No amount")
        app.pickerWheels.firstMatch.adjust(toPickerWheelValue: "200 g")
        XCTAssertTrue(app.buttons["Save 10 g"].waitForExistence(timeout: 5))
        expectAmounts("10", "6", "", in: app)
    }

    @MainActor
    func testAFoodNoSourceHasShowsItsWordsAndAnEmptyFigure() throws {
        let app = try launch("a zzzz", mode: "insulin")
        app.buttons["DictateControl"].tap()
        XCTAssertTrue(app.entryPage("carbohydrate").waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["SpokenFood"].label, "a zzzz")
        XCTAssertEqual(app.staticTexts["SpokenFoodSource"].label, "No figure found")
        expectAmounts("", "", "", in: app)
        XCTAssertFalse(app.buttons["EntrySave"].isEnabled)
        XCTAssertTrue(app.keyboards.keys["3"].waitForExistence(timeout: 5), "the figure can only be typed")
        attach(app, "No figure")
        app.keyboards.keys["3"].tap()
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 3 g")
    }

    @MainActor
    func testAQuickAddsNameOpensItsValues() throws {
        let app = try launch("a pint", mode: "insulin")
        app.buttons["DictateControl"].tap()
        XCTAssertTrue(app.entryPage("carbohydrate").waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["SpokenFood"].label, "A pint")
        XCTAssertEqual(app.textFields["EntryField.alcohol"].value as? String, "2.2")
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 17 g · 2.2 std")
        app.buttons["EntrySave"].tap()
        XCTAssertTrue(app.entryPage("carbohydrate").waitForNonExistence(timeout: 5))
        XCTAssertEqual(try AppDatabase(directory: directory).text("SELECT mark FROM event"), "quick add")
    }

    // MARK: Several records

    @MainActor
    func testTwoRecordsAreListedAndSavedTogether() throws {
        let app = try launch("a muffin and 4 units bolus and undo that", mode: "glucose")
        app.buttons["DictateControl"].tap()
        XCTAssertTrue(app.entryPage("spoken").waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["SpokenSentence"].label, "“a muffin and 4 units bolus and undo that”")
        XCTAssertEqual(app.staticTexts["SpokenFood"].label, "Muffin")
        XCTAssertEqual(app.textFields["EntryField.carbs"].value as? String, "48")
        attach(app, "Two records")
        let save = app.buttons["EntrySave"]
        XCTAssertEqual(save.label, "Save 2 records")
        XCTAssertEqual(app.buttons["EntryModeMenu"].label, "2 records")
        app.entryPage("spoken").swipeUp()
        XCTAssertEqual(app.textFields["EntryField.units"].value as? String, "4")
        XCTAssertTrue(app.staticTexts["SpokenWords"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["SpokenWords"].label, "undo that")
        attach(app, "Two records, scrolled")
        let database = try AppDatabase(directory: directory)
        XCTAssertEqual(try database.rows(in: "event"), 0)

        save.tap()
        XCTAssertTrue(app.entryPage("spoken").waitForNonExistence(timeout: 5))
        let stored = "SELECT group_concat(type || ' ' || CAST(value AS INTEGER), ', ') FROM (SELECT * FROM event ORDER BY seq)"
        XCTAssertEqual(try database.text(stored), "intake 48, insulin 4")
    }

    /// Nothing of the sentence is written, and the menu goes on without it.
    @MainActor
    func testAnotherModeDropsWhatWasSaid() throws {
        let app = try launch("4 units bolus and glucose 6.4", mode: "insulin")
        app.buttons["DictateControl"].tap()
        XCTAssertTrue(app.entryPage("spoken").waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["EntryModeMenu"].label, "2 records")
        app.buttons["EntryModeMenu"].tap()
        app.buttons.matching(NSPredicate(format: "label == 'Activity' AND NOT identifier BEGINSWITH 'HomeEntry.'")).firstMatch.tap()
        XCTAssertTrue(app.entryPage("activity").waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["SpokenSentence"].exists)
        XCTAssertEqual(try AppDatabase(directory: directory).rows(in: "event"), 0)
    }

    // MARK: Helpers

    @MainActor
    private func expectAmounts(_ carbs: String, _ protein: String, _ fat: String, in app: XCUIApplication, line: UInt = #line) {
        for (field, value) in [("carbs", carbs), ("protein", protein), ("fat", fat)] {
            XCTAssertEqual(app.textFields["EntryField.\(field)"].value as? String, value, field, line: line)
        }
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// A first launch that hears `words`, with the entry sheet open in a mode. Nil words leave the
    /// phone's own dictation.
    @MainActor
    private func launch(_ words: String?, mode: String, seed: String? = nil, bolusWhenNoKind: Bool = false) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launchEnvironment["MEDATA_DICTATION"] = words
        app.launchEnvironment["MEDATA_LOOKUP"] = foods
        app.launchEnvironment["MEDATA_SEED"] = seed
        if bolusWhenNoKind {
            // The settings' own JSON, as the property list of a launch argument takes data.
            let json = Data(#"{"bolusWhenNoKind":true}"#.utf8).map { String(format: "%02x", $0) }.joined()
            app.launchArguments = ["-voice.settings", "<\(json)>"]
        }
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 10))
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://entry/\(mode)")))
        XCTAssertTrue(app.entryPage.waitForExistence(timeout: 5), mode)
        return app
    }
}
