import XCTest

/// Remote estimation on the stub build with a provider that answers from inside the app
/// (`DebugCapture.Remote`), its settings screen and the model host's rows (estimation 12, 13.2 to 13.10, 15.2).
final class RemoteEstimationTests: MealTestCase {
    /// The default entry of `remote-models.json`.
    private let tag = "sonnet5.6"

    // MARK: the capture

    @MainActor
    func testAnAnswerTheOrderPlacesFirstShowsAppliedWithItsTagAfterEachFood() throws {
        let app = try launch("remote-on,remote-first")
        enabledShutter(in: app).tap()
        // The estimating state names the model while it waits.
        XCTAssertTrue(app.staticTexts[tag].waitForExistence(timeout: 30))
        XCTAssertTrue(app.collectionViews["MealReviewPage"].waitForExistence(timeout: 30))
        expect(record(in: app), toMatch: "Record 55 g")
        expect(app.buttons["FoodRow.1"], toMatch: "(?s).*Basmati rice.*\(tag).*")
        expect(app.buttons["FoodRow.2"], toMatch: "(?s).*Naan.*\(tag).*")
        app.buttons["MealMenu"].tap()
        XCTAssertTrue(app.buttons["Retake"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Use \(tag)"].exists)
        app.buttons["Retake"].tap()
        XCTAssertEqual(sent(), 1)
    }

    @MainActor
    func testAnAnswerHeldIsAppliedFromTheMenuAndOpeningTheMealSendsNothing() throws {
        let app = try launch("remote-on")
        capture(in: app)
        XCTAssertFalse(app.buttons["FoodRow.1"].label.contains(tag))
        XCTAssertFalse(app.buttons["FoodRow.2"].exists)
        menuItem("Use \(tag)", in: app).tap()
        expect(record(in: app), toMatch: "Record 55 g")
        expect(app.buttons["FoodRow.1"], toMatch: "(?s).*Basmati rice.*\(tag).*")
        app.buttons["MealMenu"].tap()
        XCTAssertTrue(app.buttons["Discard"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Use \(tag)"].exists)
        app.buttons["Discard"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 6)).tap()

        recordAndOpenDetail(in: app)
        expect(app.buttons["FoodRow.1"], toMatch: "(?s).*Basmati rice.*\(tag).*")
        XCTAssertEqual(sent(), 1)
        let database = try database()
        XCTAssertEqual(try database.text("SELECT applied FROM meal_remote"), "user")
        XCTAssertEqual(try database.text("SELECT way FROM meal_remote"), "whole")
        XCTAssertEqual(try database.text("SELECT outcome FROM meal_remote"), "answered")
    }

    @MainActor
    func testAFailureAnInvalidAnswerAndATimeoutEachShowTheEstimateWithNoError() throws {
        for (option, outcome) in [("remote-fail", "network_error"), ("remote-invalid", "invalid"), ("remote-late", "timeout")] {
            let app = try launch("remote-on,remote-first,\(option)")
            if option == "remote-late" {
                app.buttons["CaptureClose"].tap()
                openRemoteSettings(in: app)
                for _ in 0..<2 { app.buttons["RemoteTimeout-Decrement"].tap() }
                expect(app.buttons["RemoteTimeout-Increment"], toMatch: "Timeout, 5 s, .*")
                try openCapture(in: app)
            }
            capture(in: app)
            XCTAssertFalse(app.buttons["FoodRow.1"].label.contains(tag), option)
            XCTAssertFalse(app.alerts.firstMatch.exists, option)
            record(in: app).tap()
            _ = mealRow(in: app)
            XCTAssertEqual(try database().text("SELECT outcome FROM meal_remote ORDER BY rowid DESC"), outcome)
            app.terminate()
        }
    }

    @MainActor
    func testAValidAnswerAfterARefusalIsAMealWithoutMeasurementsAndAnyOtherResultLeavesTheRefusal() throws {
        var app = try launch("remote-on,refuse-noScale")
        capture(in: app)
        XCTAssertTrue(app.staticTexts["Made without measurements"].waitForExistence(timeout: 5))
        expect(record(in: app), toMatch: "Record 25 g")
        expect(app.buttons["FoodRow.1"], toMatch: "(?s).*Naan.*\(tag).*")
        app.terminate()

        app = try launch("remote-on,refuse-noScale,remote-fail")
        enabledShutter(in: app).tap()
        XCTAssertTrue(app.descendants(matching: .any)["RefusalHint"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.collectionViews["MealReviewPage"].exists)
    }

    @MainActor
    func testAValidAnswerAfterAnErrorIsAMealAndAnyOtherResultLeavesTheError() throws {
        var app = try launch("remote-on,fail-memory")
        capture(in: app)
        XCTAssertTrue(app.staticTexts["Made without measurements"].waitForExistence(timeout: 5))
        expect(record(in: app), toMatch: "Record 25 g")
        recordAndOpenDetail(in: app)
        XCTAssertTrue(app.staticTexts["Made without measurements"].waitForExistence(timeout: 5))
        expect(app.buttons["FoodRow.1"], toMatch: "(?s).*Naan.*\(tag).*")
        expect(app.descendants(matching: .any)["OutlinedPhoto"], value: "outlined 1, selected none")
        app.terminate()

        app = try launch("remote-on,fail-memory,remote-fail")
        enabledShutter(in: app).tap()
        let hint = app.descendants(matching: .any)["RefusalHint"]
        XCTAssertTrue(hint.waitForExistence(timeout: 30))
        XCTAssertTrue(hint.label.contains("out of memory"), hint.label)
        XCTAssertFalse(app.collectionViews["MealReviewPage"].exists)
    }

    // MARK: the settings screen

    @MainActor
    func testTheScreenOffersTheModelTheKeysAndTheTimeoutWhileItsSwitchIsOn() throws {
        let app = try launch()
        app.buttons["CaptureClose"].tap()
        openRemoteSettings(in: app)
        let isOn = app.switches["RemoteEstimationSwitch"]
        XCTAssertEqual(isOn.value as? String, "0")
        XCTAssertFalse(app.secureTextFields["RemoteKey.anthropic"].exists)
        isOn.switches.firstMatch.tap()

        XCTAssertTrue(app.staticTexts["RemoteKeyNeeded"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["RemoteKeyNeeded"].label, "A key is needed")
        XCTAssertTrue(app.secureTextFields["RemoteKey.openai"].exists)
        let key = app.secureTextFields["RemoteKey.anthropic"]
        key.tap()
        key.typeText("a key\n")
        expectGone(app.staticTexts["RemoteKeyNeeded"])

        expect(app.buttons["RemoteTimeout-Increment"], toMatch: "Timeout, 15 s, .*")
        app.buttons["RemoteTimeout-Increment"].tap()
        expect(app.buttons["RemoteTimeout-Increment"], toMatch: "Timeout, 20 s, .*")
        for _ in 0..<3 { app.buttons["RemoteTimeout-Decrement"].tap() }
        expect(app.buttons["RemoteTimeout-Increment"], toMatch: "Timeout, 5 s, .*")
        XCTAssertFalse(app.buttons["RemoteTimeout-Decrement"].isEnabled)

        // A model of the other provider needs that provider's key.
        app.buttons["RemoteModel"].tap()
        let other = app.buttons["GPT-6.2 Sol"]
        XCTAssertTrue(other.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["GPT-6.3 Astra"].exists && app.buttons["Claude Opus 5.6"].exists)
        other.tap()
        XCTAssertTrue(app.staticTexts["RemoteKeyNeeded"].waitForExistence(timeout: 5))

        // The Settings row and About name the entry selected.
        app.navigationBars.buttons.firstMatch.tap()
        expect(app.collectionViews["SettingsPage"].buttons["SettingsRow.remoteEstimation"], toMatch: "(?s)Remote estimation.*GPT-6.2 Sol.*")
        app.collectionViews["SettingsPage"].buttons["SettingsRow.about"].tap()
        let sent = app.staticTexts["Meal photos are sent to OpenAI (gpt6.2-sol) when estimating."]
        // Below the data sources, which are more than a screen; the page builds only what it shows.
        XCTAssertTrue(app.collectionViews["AboutPage"].waitForExistence(timeout: 5))
        for _ in 0..<6 where !sent.exists { app.swipeUp() }
        XCTAssertTrue(sent.waitForExistence(timeout: 5))
    }

    @MainActor
    func testARefusedRequestsReasonShowsUntilOneIsAnswered() throws {
        let reason = "Your credit balance is too low."
        var app = try launch("remote-on,remote-refuse")
        capture(in: app)
        menuItem("Discard", in: app).tap()
        openRemoteSettings(in: app)
        expect(app.staticTexts["RemoteLastRefusal"], toMatch: NSRegularExpression.escapedPattern(for: reason))
        app.terminate()

        app = try launch("remote-on", resettingDefaults: false)
        capture(in: app)
        menuItem("Discard", in: app).tap()
        openRemoteSettings(in: app)
        XCTAssertTrue(app.switches["RemoteEstimationSwitch"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["RemoteLastRefusal"].exists)
    }

    @MainActor
    func testWithTheSwitchTurnedOffTheNextCaptureSendsNothingAndTheRecordedTagStays() throws {
        let app = try launch("remote-on,remote-first")
        capture(in: app)
        record(in: app).tap()
        _ = mealRow(in: app)
        XCTAssertEqual(sent(), 1)

        openRemoteSettings(in: app)
        app.switches["RemoteEstimationSwitch"].switches.firstMatch.tap()
        XCTAssertTrue(app.secureTextFields["RemoteKey.anthropic"].waitForNonExistence(timeout: 5))
        try openCapture(in: app)
        capture(in: app)
        XCTAssertFalse(app.buttons["FoodRow.1"].label.contains(tag))
        XCTAssertEqual(sent(), 1)
        menuItem("Discard", in: app).tap()
        openDetail(in: app)
        expect(app.buttons["FoodRow.1"], toMatch: "(?s).*Basmati rice.*\(tag).*")
    }

    // MARK: the model host

    @MainActor
    func testTheModelHostRowsShowOnlyWithDeveloperModeOnAndAreOffByDefault() throws {
        let app = try launch()
        app.buttons["CaptureClose"].tap()
        expectCoverClosed(in: app)
        app.tabBars.buttons["Settings"].tap()
        app.collectionViews["SettingsPage"].buttons["SettingsRow.developer"].tap()
        let mode = app.switches["DeveloperModeSwitch"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches["ModelHostSwitch"].exists)
        XCTAssertFalse(app.textFields["ModelHostAddress"].exists)
        mode.switches.firstMatch.tap()
        // The rows are the page's last.
        XCTAssertTrue(app.switches["DepthSensorOffSwitch"].waitForExistence(timeout: 5))
        app.collectionViews["DeveloperPage"].swipeUp()

        let host = app.switches["ModelHostSwitch"]
        XCTAssertTrue(host.waitForExistence(timeout: 5))
        XCTAssertEqual(host.label, "Model host")
        XCTAssertEqual(host.value as? String, "0")
        host.switches.firstMatch.tap()
        // An address off the local network: nothing is sent to it, and nothing is shown.
        app.textFields["ModelHostAddress"].tap()
        app.textFields["ModelHostAddress"].typeText("203.0.113.9\n")
        try openCapture(in: app)
        capture(in: app)
        record(in: app).tap()
        _ = mealRow(in: app)
        XCTAssertEqual(try database().text("SELECT source FROM meal_model WHERE role = 'segmenter'"), "stub")
    }

    // MARK: steps

    @MainActor
    private func openRemoteSettings(in app: XCUIApplication) {
        expectCoverClosed(in: app)
        XCTAssertTrue(app.tabBars.buttons["Settings"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Settings"].tap()
        let row = app.collectionViews["SettingsPage"].buttons["SettingsRow.remoteEstimation"]
        if row.waitForExistence(timeout: 3) { row.tap() }
        XCTAssertTrue(app.switches["RemoteEstimationSwitch"].waitForExistence(timeout: 5))
    }

    /// How many requests the provider was sent.
    private func sent() -> Int {
        (try? String(contentsOfFile: "\(directory)/remote-sent", encoding: .utf8))?.split(separator: "\n").count ?? 0
    }
}
