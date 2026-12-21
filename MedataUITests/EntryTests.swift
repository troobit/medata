import XCTest

/// The entry sheet (records 2.1, 2.3, 2.7, 3.1, 4.3). Each test starts as a first launch, so the
/// preset list holds the three starting presets. The editor is opened from Records, and its tests
/// are with the Records page's. What the insulin form opens with is in `InsulinSheetTests`.
final class EntryTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    @MainActor
    func testEachModeOpensFromItsLinkOnItsOwnForm() throws {
        let links = [
            ("carbohydrate", "intake", "Carbohydrate"), ("insulin", "insulin", "Insulin"),
            ("glucose", "glucose", "Glucose"), ("activity", "activity", "Activity"),
        ]
        for (link, mode, title) in links {
            let app = try launch(link)
            XCTAssertTrue(app.entryPage(mode).exists, link)
            XCTAssertEqual(app.buttons["EntryModeMenu"].label, title, link)
        }
    }

    @MainActor
    func testTheModeMenuSwitchesToEachOtherMode() throws {
        let app = try launch("insulin")
        for (title, mode) in [("Glucose", "glucose"), ("Activity", "activity"), ("Carbohydrate", "intake"), ("Insulin", "insulin")] {
            app.buttons["EntryModeMenu"].tap()
            // Home, behind the sheet, has buttons with the same titles.
            app.buttons.matching(NSPredicate(format: "label == %@ AND NOT identifier BEGINSWITH 'HomeEntry.'", title)).firstMatch.tap()
            XCTAssertTrue(app.entryPage(mode).waitForExistence(timeout: 5), title)
            XCTAssertEqual(app.buttons["EntryModeMenu"].label, title)
        }
    }

    @MainActor
    func testInsulinAndGlucoseOpenWithTheNumberPadShowing() throws {
        // A new dose opens on a value, so its form can be saved as it is.
        for (mode, savable) in [("insulin", true), ("glucose", false)] {
            let app = try launch(mode)
            XCTAssertTrue(app.keyboards.keys["1"].waitForExistence(timeout: 5), "\(mode) shows the number pad")
            XCTAssertFalse(app.keyboards.keys["q"].exists, "\(mode) shows digits only")
            XCTAssertEqual(app.buttons["EntrySave"].isEnabled, savable, mode)
        }
    }

    /// Three digits and the save control (2.7): nothing is tapped first.
    @MainActor
    func testGlucoseSavesInFourInteractions() throws {
        let app = try launch("glucose")
        XCTAssertTrue(app.keyboards.keys["1"].waitForExistence(timeout: 5))
        for digit in ["1", "2", "1"] {
            app.keyboards.keys[digit].tap()
        }
        let save = app.buttons["EntrySave"]
        XCTAssertEqual(save.label, "Save 12.1 mmol/L")
        XCTAssertEqual(app.textFields["EntryField.glucose"].value as? String, "12.1")
        save.tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5), "the sheet closes once the reading is written")
    }

    @MainActor
    func testDeleteRemovesDigitsAndADigitPastTheMaximumIsDiscarded() throws {
        let app = try launch("insulin")
        XCTAssertTrue(app.keyboards.keys["6"].waitForExistence(timeout: 5))
        let save = app.buttons["EntrySave"]
        for digit in ["6", "1"] {
            app.keyboards.keys[digit].tap()
        }
        XCTAssertEqual(save.label, "Save 6 U bolus", "61 is above the maximum")
        app.keyboards.keys["0"].tap()
        XCTAssertEqual(save.label, "Save 60 U bolus")
        app.keyboards.keys["Delete"].tap()
        app.keyboards.keys["Delete"].tap()
        XCTAssertFalse(save.isEnabled, "the field is empty again")
        app.keyboards.keys["Delete"].tap()
        app.keyboards.keys["4"].tap()
        XCTAssertEqual(save.label, "Save 4 U bolus")
    }

    /// One interaction (2.7): the sheet opens on the preset list and a tap is the whole entry. The
    /// insulin form then takes its place, as after every new intake that suggests a dose.
    @MainActor
    func testAPresetTapWritesAndCloses() throws {
        let app = try launch("carbohydrate")
        for name in ["A pint", "Chips", "🥣 Weetbix"] {
            XCTAssertTrue(app.buttons["Preset.\(name)"].exists, name)
        }
        XCTAssertFalse(app.datePickers["EntryTime"].exists, "the preset list offers no time")
        app.buttons["Preset.Chips"].tap()
        XCTAssertTrue(app.entryPage("intake").waitForNonExistence(timeout: 5), "the list closes once the intake is written")
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 5))
    }

    @MainActor
    func testEnterAmountShowsTheAmountFormWhichSavesAfterItsDigits() throws {
        let app = try launch("carbohydrate")
        app.buttons["EnterAmount"].tap()
        XCTAssertTrue(app.entryPage("carbohydrate").waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["EntryModeMenu"].label, "Carbohydrate")
        XCTAssertTrue(app.keyboards.keys["6"].waitForExistence(timeout: 5))
        app.keyboards.keys["6"].tap()
        app.keyboards.keys["2"].tap()
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 62 g")
        XCTAssertEqual(app.buttons["EntrySaveAndAddPreset"].label, "Save 62 g and add preset")
        app.buttons["EntrySave"].tap()
        XCTAssertTrue(app.entryPage("carbohydrate").waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testSaveAndAddPresetAsksOnlyForANameAndThePresetJoinsTheList() throws {
        let app = try launch("carbohydrate")
        app.buttons["EnterAmount"].tap()
        XCTAssertTrue(app.keyboards.keys["1"].waitForExistence(timeout: 5))
        app.keyboards.keys["1"].tap()
        app.keyboards.keys["5"].tap()
        app.buttons["EntrySaveAndAddPreset"].tap()

        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertEqual(alert.textFields.count, 1)
        XCTAssertFalse(alert.buttons["Save"].isEnabled, "a preset needs a name")
        alert.textFields.firstMatch.typeText("Toast")
        alert.buttons["Save"].tap()
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 10))
        app.close(.entry("insulin"))

        try open("carbohydrate", in: app)
        XCTAssertTrue(app.buttons["Preset.Toast"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testPresetsAreAddedChangedAndDeletedFromTheList() throws {
        let app = try launch("carbohydrate")

        app.buttons["PresetsAdd"].tap()
        XCTAssertTrue(app.collectionViews["PresetEditorPage"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["PresetSave"].isEnabled)
        app.textFields["PresetName"].tap()
        app.textFields["PresetName"].typeText("Banana")
        app.textFields["EntryField.carbs"].tap()
        app.textFields["EntryField.carbs"].typeText("23")
        app.buttons["PresetSave"].tap()
        XCTAssertTrue(app.buttons["Preset.Banana"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Preset.Banana"].label.contains("23 g"))

        // With `Edit` on, a tap opens the preset and writes nothing.
        app.buttons["PresetsEdit"].tap()
        app.buttons["Preset.Banana"].tap()
        XCTAssertTrue(app.collectionViews["PresetEditorPage"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["EntryField.carbs"].value as? String, "23")
        app.textFields["EntryField.carbs"].tap()
        app.textFields["EntryField.carbs"].typeText("30")
        app.buttons["PresetSave"].tap()
        XCTAssertTrue(app.collectionViews["PresetEditorPage"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Preset.Banana"].label.contains("30 g"))
        app.buttons["PresetsEdit"].tap()

        app.buttons["Preset.Banana"].swipeLeft()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["Preset.Banana"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.entryPage("intake").exists, "the list is still open")
    }

    @MainActor
    func testClosingAFormWithInputWritesNothingAndTheNextOneOpensEmpty() throws {
        let app = try launch("glucose")
        XCTAssertTrue(app.keyboards.keys["6"].waitForExistence(timeout: 5))
        app.keyboards.keys["6"].tap()
        app.keyboards.keys["2"].tap()
        app.close(.entry("glucose"))

        try open("glucose", in: app)
        XCTAssertTrue(app.entryPage("glucose").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["EntrySave"].isEnabled)
        XCTAssertEqual(app.textFields["EntryField.glucose"].value as? String, "")
    }

    // MARK: Helpers

    /// A first launch, with the entry sheet opened in a mode by its link.
    @MainActor
    private func launch(_ mode: String) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 10))
        try open(mode, in: app)
        XCTAssertTrue(app.entryPage.waitForExistence(timeout: 5), mode)
        return app
    }

    @MainActor
    private func open(_ mode: String, in app: XCUIApplication) throws {
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://entry/\(mode)")))
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5), mode)
    }
}
