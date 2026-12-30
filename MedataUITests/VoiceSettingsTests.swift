import XCTest

/// Settings › Voice (voice 1.5, 10.2).
final class VoiceSettingsTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    /// The switch as the page writes it is the one a spoken dose is read with, on and off.
    @MainActor
    func testTheSwitchStartsOffIsKeptBetweenLaunchesAndSetsTheKindOfASpokenDose() throws {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launch()
        openVoice(in: app)
        XCTAssertEqual(noKindSwitch(in: app).label, "Bolus when no kind is said")
        XCTAssertEqual(noKindSwitch(in: app).value as? String, "0", "off at a first launch")
        attach(app, "Voice settings")
        setNoKindSwitch(true, in: app)

        app.terminate()
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = nil
        app.launchEnvironment["MEDATA_DICTATION"] = "4 units"
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 10))
        try dictateDose(in: app)
        XCTAssertTrue(app.buttons["Bolus"].isSelected)
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 4 U bolus")

        app.terminate()
        app.launch()
        openVoice(in: app)
        XCTAssertEqual(noKindSwitch(in: app).value as? String, "1", "kept between launches")
        setNoKindSwitch(false, in: app)
        try dictateDose(in: app)
        XCTAssertFalse(app.buttons["Bolus"].isSelected)
        XCTAssertFalse(app.buttons["Basal"].isSelected)
        XCTAssertFalse(app.buttons["EntrySave"].isEnabled)
    }

    @MainActor
    func testEachShortcutsStepsNameItsActionAndTheValueToAskFor() {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launch()
        openVoice(in: app)

        for (row, title, action, value) in [
            ("dose", "Quick dose", "Add insulin dose", "Units"),
            ("food", "Quick food", "Record food", "Food"),
            ("reading", "Quick reading", "Record glucose", "Value"),
        ] {
            let link = app.buttons["VoiceSteps.\(row)"]
            XCTAssertEqual(link.label, title)
            link.tap()
            let page = app.collectionViews["VoiceStepsPage"]
            XCTAssertTrue(page.waitForExistence(timeout: 5), title)
            XCTAssertTrue(app.navigationBars[title].exists)
            // The copy is what is under test here, so it is read as text.
            let steps = page.staticTexts.allElementsBoundByIndex.map(\.label)
            XCTAssertTrue(steps.contains { $0.contains(action) }, "\(steps)")
            XCTAssertTrue(steps.contains { $0.contains(value) && $0.contains("Ask Each Time") }, "\(steps)")
            XCTAssertTrue(steps.contains { $0.contains("name of your own") && $0.contains(title.lowercased()) }, "\(steps)")
            XCTAssertEqual(steps.contains { $0.contains("Kind") }, row == "dose", "\(steps)")
            attach(app, title)
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(page.waitForNonExistence(timeout: 5))
        }
    }

    @MainActor
    private func openVoice(in app: XCUIApplication) {
        app.tabBars.buttons["Settings"].tap()
        app.collectionViews["SettingsPage"].buttons["SettingsRow.voice"].tap()
        XCTAssertTrue(app.collectionViews["VoiceSettingsPage"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func noKindSwitch(in app: XCUIApplication) -> XCUIElement {
        app.switches["VoiceBolusWhenNoKind"]
    }

    @MainActor
    private func setNoKindSwitch(_ on: Bool, in app: XCUIApplication) {
        let toggle = noKindSwitch(in: app)
        toggle.switches.firstMatch.tap()
        let value = on ? "1" : "0"
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
    }

    /// Dictates `MEDATA_DICTATION` on the entry sheet and waits for the insulin form.
    @MainActor
    private func dictateDose(in app: XCUIApplication) throws {
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://entry/glucose")))
        XCTAssertTrue(app.entryPage("glucose").waitForExistence(timeout: 10))
        app.buttons["DictateControl"].tap()
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields["EntryField.units"].value as? String, "4")
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
