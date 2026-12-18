import XCTest

/// The entry sheet (records 2.1, 2.3–2.7, 3.1, 4.3). Each test opens it with a link while the app
/// runs, as the Home buttons and widgets will. The app starts with no stored settings, so the
/// starting presets are present.
final class EntryTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launch()
        return app
    }

    @MainActor
    private func open(_ link: String, in app: XCUIApplication) throws {
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: link)))
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5), link)
    }

    @MainActor
    private func press(_ keys: String, in app: XCUIApplication) {
        for key in keys {
            app.keys[String(key)].tap()
        }
    }

    /// Waits for `element`'s accessibility value to read `value`.
    @MainActor
    private func expect(_ element: XCUIElement, toRead value: String, _ message: String = "") {
        let reads = NSPredicate(format: "value == %@", value)
        let wait = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: reads, object: element)], timeout: 5)
        XCTAssertEqual(wait, .completed, "\(message) reads \(String(describing: element.value)), not \(value)")
    }

    @MainActor
    func testTheModeMenuSwitchesMode() throws {
        let app = launch()
        try open("medata://entry/insulin", in: app)
        app.expect(.entry("insulin"), after: "insulin link")

        for (item, mode) in [("Glucose", "glucose"), ("Activity", "activity"), ("Carbohydrate", "intake"), ("Insulin", "insulin")] {
            app.buttons["EntryModeMenu"].tap()
            app.buttons[item].tap()
            XCTAssertTrue(app.entryPage(mode).waitForExistence(timeout: 5), "the menu's \(item) shows \(mode)")
        }

        app.buttons["EntryModeMenu"].tap()
        app.buttons["Carbohydrate"].tap()
        app.buttons["EnterAmount"].tap()
        XCTAssertTrue(app.entryPage("carbohydrate").waitForExistence(timeout: 5), "Enter amount shows the amount form")
        XCTAssertTrue(app.buttons["EntryModeMenu"].exists, "the amount form keeps the menu")
    }

    @MainActor
    func testInsulinAndGlucoseOpenWithTheNumberPad() throws {
        let app = launch()
        for mode in ["insulin", "glucose"] {
            try open("medata://entry/\(mode)", in: app)
            app.expect(.entry(mode), after: mode)
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "\(mode) shows the number pad")
            app.close(.entry(mode))
        }
    }

    /// Three digits, then save (2.7).
    @MainActor
    func testGlucoseSavesInFourInteractions() throws {
        let app = launch()
        try open("medata://entry/glucose", in: app)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))

        press("121", in: app)
        expect(app.descendants(matching: .any)["GlucoseValue"], toRead: "12.1 mmol/L")
        app.buttons["Save 12.1 mmol/L"].tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5), "the sheet closes once the reading is written")
    }

    @MainActor
    func testDeleteRemovesTheRightmostDigitAndADigitAfterADeleteIsTyped() throws {
        let app = launch()
        try open("medata://entry/glucose", in: app)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let field = app.descendants(matching: .any)["GlucoseValue"]

        press("121", in: app)
        app.keys["Delete"].tap()
        expect(field, toRead: "1.2 mmol/L", "after a delete")
        press("5", in: app)
        expect(field, toRead: "12.5 mmol/L", "a digit right after a delete")
        for _ in 0 ..< 4 {
            app.keys["Delete"].tap()
        }
        expect(field, toRead: "", "deleted to empty")
        XCTAssertFalse(app.buttons["Save"].isEnabled, "nothing to save")
        press("3001", in: app)
        expect(field, toRead: "30.0 mmol/L", "a digit past the maximum is discarded")
    }

    /// One tap on a preset (2.7, 4.3).
    @MainActor
    func testAPresetTapWritesAndCloses() throws {
        let app = launch()
        try open("medata://entry/carbohydrate", in: app)
        app.expect(.entry("intake"), after: "carbohydrate link")

        let chips = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chips'")).firstMatch
        XCTAssertTrue(chips.waitForExistence(timeout: 5))
        chips.tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5), "the sheet closes once the intake is written")
    }

    @MainActor
    func testTypedCarbohydrateSavesWithItsAmountOnTheButton() throws {
        let app = launch()
        try open("medata://entry/carbohydrate", in: app)
        app.buttons["EnterAmount"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the amount form opens on carbohydrate")

        press("62", in: app)
        XCTAssertTrue(app.buttons["EntrySaveAndAddPreset"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["EntrySaveAndAddPreset"].label, "Save 62 g and add preset")
        app.buttons["Save 62 g"].tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testActivityOfTheLastKindSavesInOneTap() throws {
        let app = launch()
        try open("medata://entry/activity", in: app)
        app.expect(.entry("activity"), after: "activity link")
        let save = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save '")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
    }
}
