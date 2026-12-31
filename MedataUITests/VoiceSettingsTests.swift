import XCTest

/// Settings › Voice (voice 1.5, 10.2): the switch, and the steps to make each of the three shortcuts.
final class VoiceSettingsTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testBolusWhenNoKindIsOffAtAFirstLaunchAndStaysAsSetAcrossARelaunch() {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launch()
        openVoice(in: app)

        let toggle = app.switches["VoiceBolusWhenNoKind"]
        XCTAssertEqual(toggle.label, "Bolus when no kind is said")
        XCTAssertEqual(toggle.value as? String, "0", "off at a first launch")
        // The row's own switch, not the middle of the row, which holds the label.
        toggle.switches.firstMatch.tap()
        XCTAssertEqual(toggle.value as? String, "1")

        app.terminate()
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = nil
        app.launch()
        openVoice(in: app)
        XCTAssertEqual(toggle.value as? String, "1", "on across a relaunch")
        toggle.switches.firstMatch.tap()
        XCTAssertEqual(toggle.value as? String, "0")

        app.terminate()
        app.launch()
        openVoice(in: app)
        XCTAssertEqual(toggle.value as? String, "0", "off across a relaunch")
    }

    @MainActor
    func testEachShortcutOpensItsStepsNamingTheActionTheValueToAskForAndThatTheUserNamesIt() {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launch()
        openVoice(in: app)

        let shortcuts = [
            ("dose", "Quick dose", "Add insulin dose", "Units"),
            ("food", "Quick food", "Record food", "Food"),
            ("reading", "Quick reading", "Record glucose", "Value"),
        ]
        for (shortcut, title, action, value) in shortcuts {
            let row = app.buttons["VoiceSteps.\(shortcut)"]
            XCTAssertEqual(row.label, title)
            row.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), title)

            // The copy is what is under test here, so each step is read.
            let actionStep = app.staticTexts["VoiceStep.action"].label
            XCTAssertTrue(actionStep.contains(action), actionStep)
            let valueStep = app.staticTexts["VoiceStep.value"].label
            XCTAssertTrue(valueStep.contains(value) && valueStep.contains("Ask Each Time"), valueStep)
            // The other two values of the three are not the one left open.
            for other in shortcuts.map(\.3) where other != value {
                XCTAssertFalse(valueStep.contains(other), valueStep)
            }
            let nameStep = app.staticTexts["VoiceStep.name"].label
            XCTAssertTrue(nameStep.contains("Name the shortcut"), nameStep)

            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(row.waitForExistence(timeout: 5), "back from \(title)")
        }
    }

    @MainActor
    private func openVoice(in app: XCUIApplication) {
        app.tabBars.buttons["Settings"].tap()
        let row = app.collectionViews["SettingsPage"].buttons["SettingsRow.voice"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.collectionViews["VoiceSettingsPage"].waitForExistence(timeout: 5))
    }
}
