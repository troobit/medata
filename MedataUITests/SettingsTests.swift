import XCTest

/// Settings, the Developer page and About (platform 4.4, 4.6, 4.8, 8.1–8.4). Each test starts as a first launch:
/// a Debug build given `MEDATA_RESET_DEFAULTS` clears its settings before it reads them.
final class SettingsTests: XCTestCase {
    private let rowsWithDeveloperModeOff = ["Glucose", "Capture", "Insulin", "Remote estimation", "Export", "About", "Developer"]
    private let developerRows = ["Estimation log", "Benchmark"]

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testTheRowsFollowDeveloperModeWithNoRelaunch() {
        let app = launchFresh()
        XCTAssertEqual(rows(in: app), rowsWithDeveloperModeOff)

        openDeveloper(in: app)
        setDeveloperMode(true, in: app)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertEqual(rows(in: app), rowsWithDeveloperModeOff + developerRows)

        openDeveloper(in: app)
        setDeveloperMode(false, in: app)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertEqual(rows(in: app), rowsWithDeveloperModeOff)
    }

    @MainActor
    func testTheDeveloperPageShowsTheSizeAndDeleteWithTheSwitchOffAndOn() {
        let app = launchFresh()
        openDeveloper(in: app)

        let toggle = developerModeSwitch(in: app)
        XCTAssertEqual(toggle.value as? String, "0", "off on first launch")
        XCTAssertTrue(app.staticTexts["Collected data"].exists)
        XCTAssertTrue(app.buttons["Delete collected data"].exists)

        setDeveloperMode(true, in: app)
        XCTAssertTrue(app.staticTexts["Collected data"].exists)
        XCTAssertTrue(app.buttons["Delete collected data"].exists)
    }

    /// No model or food database supplies a licence record yet, and remote estimation is off.
    @MainActor
    func testAboutShowsTheLegalLinesTheMethodAndTheStampAndNoUnsuppliedAttribution() {
        let app = launchFresh()
        app.collectionViews["SettingsPage"].buttons["About"].tap()

        let texts = app.staticTexts
        XCTAssertTrue(texts["Not a medical device"].waitForExistence(timeout: 5))
        XCTAssertTrue(texts["All processing is on-device where possible."].exists)
        XCTAssertFalse(texts.containing(label: "Meal photos are sent").exists)
        XCTAssertTrue(texts.matching(NSPredicate(format: "label BEGINSWITH %@", "The phone outlines the foods")).firstMatch.exists)
        XCTAssertTrue(
            texts.matching(NSPredicate(format: "label MATCHES %@", "Build, [0-9a-f]{7,}(-dirty)?-[0-9]{8}-[0-9]{6}")).firstMatch.exists,
            "the build stamp"
        )
        for source in ["CoFID", "AFCD", "USDA", "Open Food Facts", "Nutrition5k", "Food Recognition", "MetaFood3D", "licence not recorded"] {
            XCTAssertFalse(texts.containing(label: source).exists, "\(source) was not supplied")
        }
    }

    @MainActor
    private func launchFresh() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launch()
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.collectionViews["SettingsPage"].waitForExistence(timeout: 10))
        return app
    }

    /// The titles of Settings' rows, top to bottom.
    @MainActor
    private func rows(in app: XCUIApplication) -> [String] {
        let list = app.collectionViews["SettingsPage"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        return list.buttons.allElementsBoundByIndex
            .sorted { $0.frame.minY < $1.frame.minY }
            .map(\.label)
    }

    @MainActor
    private func openDeveloper(in app: XCUIApplication) {
        app.collectionViews["SettingsPage"].buttons["Developer"].tap()
        XCTAssertTrue(developerModeSwitch(in: app).waitForExistence(timeout: 5))
    }

    @MainActor
    private func developerModeSwitch(in app: XCUIApplication) -> XCUIElement {
        app.switches["Developer mode"]
    }

    @MainActor
    private func setDeveloperMode(_ on: Bool, in app: XCUIApplication) {
        let toggle = developerModeSwitch(in: app)
        // The row's own switch, not the middle of the row, which holds the label.
        toggle.switches.firstMatch.tap()
        let value = on ? "1" : "0"
        let wait = XCTWaiter.wait(
            for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: toggle)],
            timeout: 5
        )
        XCTAssertEqual(wait, .completed, "developer mode is \(on ? "on" : "off")")
    }
}

private extension XCUIElementQuery {
    func containing(label text: String) -> XCUIElement {
        matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }
}
