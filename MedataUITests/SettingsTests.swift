import XCTest

final class SettingsTests: XCTestCase {
    private static let rows = ["glucose", "capture", "insulin", "remoteEstimation", "export", "about", "developer"]
    private static let developerRows = ["estimationLog", "benchmark"]

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testRowsWithDeveloperModeOffAndOnWithNoRelaunch() {
        let app = launchToSettings()
        XCTAssertEqual(rows(in: app), Self.rows)
        XCTAssertFalse(app.buttons["settings.export"].isEnabled, "Export has no action until records supplies one")

        setDeveloperMode(on: true, in: app)
        XCTAssertEqual(rows(in: app), Self.rows + Self.developerRows)

        setDeveloperMode(on: false, in: app)
        XCTAssertEqual(rows(in: app), Self.rows)
    }

    @MainActor
    func testDeveloperPageShowsTheSwitchTheSizeAndDeleteWithTheSwitchOffAndOn() {
        let app = launchToSettings()
        app.buttons["settings.developer"].tap()

        let toggle = app.switches["developer.switch"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0", "off on first launch")
        assertShowsSizeAndDelete(in: app)

        tap(toggle)
        XCTAssertEqual(toggle.value as? String, "1")
        assertShowsSizeAndDelete(in: app)
    }

    @MainActor
    func testEachRowWithAPageOpensIt() {
        let app = launchToSettings()
        setDeveloperMode(on: true, in: app)

        for row in Self.rows + Self.developerRows where row != "export" {
            app.buttons["settings.\(row)"].tap()
            XCTAssertTrue(element("page.settings.\(row)", in: app).waitForExistence(timeout: 5), row)
            back(in: app)
        }
    }

    @MainActor
    func testAboutShowsTheLegalLinesAndTheStamp() {
        let app = launchToSettings()
        app.buttons["settings.about"].tap()

        XCTAssertTrue(app.staticTexts["Not a medical device"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["All processing is on-device where possible."].exists)
        let stamp = app.staticTexts["about.stamp"]
        XCTAssertTrue(stamp.exists)
        XCTAssertNotNil(stamp.label.wholeMatch(of: /[0-9a-f]{7,}(-dirty)?-\d{8}-\d{6}/), stamp.label)
    }

    /// Starts from the defaults of a first launch, so developer mode is off.
    @MainActor
    private func launchToSettings() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-freshDefaults", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["tab.settings"].waitForExistence(timeout: 10))
        app.buttons["tab.settings"].tap()
        XCTAssertTrue(app.buttons["settings.glucose"].waitForExistence(timeout: 5))
        return app
    }

    /// The identifiers of the Settings rows, top to bottom, without their `settings.` prefix.
    @MainActor
    private func rows(in app: XCUIApplication) -> [String] {
        XCTAssertTrue(app.buttons["settings.glucose"].waitForExistence(timeout: 5))
        return app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'settings.'"))
            .allElementsBoundByIndex.map { String($0.identifier.dropFirst("settings.".count)) }
    }

    /// From Settings: opens Developer, sets the switch and comes back.
    @MainActor
    private func setDeveloperMode(on: Bool, in app: XCUIApplication) {
        app.buttons["settings.developer"].tap()
        let toggle = app.switches["developer.switch"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        if (toggle.value as? String == "1") != on { tap(toggle) }
        XCTAssertEqual(toggle.value as? String, on ? "1" : "0")
        back(in: app)
    }

    /// A tap in the middle of a switch's row does not always reach the switch itself.
    @MainActor
    private func tap(_ toggle: XCUIElement) {
        let inner = toggle.switches.firstMatch
        if inner.exists { inner.tap() } else { toggle.tap() }
    }

    @MainActor
    private func assertShowsSizeAndDelete(in app: XCUIApplication) {
        XCTAssertTrue(element("developer.size", in: app).exists)
        XCTAssertTrue(app.buttons["developer.delete"].exists)
        XCTAssertEqual(app.buttons["developer.delete"].label, "Delete collected data")
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor
    private func back(in app: XCUIApplication) {
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["settings.glucose"].waitForExistence(timeout: 5))
    }
}
