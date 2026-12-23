import XCTest

/// Settings, the Developer page and About (platform 4.4, 4.6, 4.8, 8.1–8.4). Each test starts as a first launch:
/// a Debug build given `MEDATA_RESET_DEFAULTS` clears its settings before it reads them. Rows are found by
/// their identifiers, `SettingsRow.<case>` from `SettingsPage.Row`.
final class SettingsTests: XCTestCase {
    private let rowsWithDeveloperModeOff = [
        "glucose", "capture", "insulin", "remoteEstimation", "export", "about", "developer",
    ]
    private let developerRows = ["estimationLog", "benchmark"]
    /// Each row that opens a page, with the identifier that page carries.
    private let pages = [
        ("glucose", "GlucoseSettingsPage"),
        ("capture", "CaptureSettingsPage"),
        ("insulin", "InsulinSettingsPage"),
        ("remoteEstimation", "RemoteEstimationSettingsPage"),
        ("about", "AboutPage"),
        ("developer", "DeveloperPage"),
        ("estimationLog", "EstimationLogPage"),
        ("benchmark", "BenchmarkPage"),
    ]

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
    func testEachRowOpensItsPage() {
        let app = launchFresh()
        openDeveloper(in: app)
        setDeveloperMode(true, in: app)
        app.navigationBars.buttons.firstMatch.tap()

        for (row, page) in pages {
            app.collectionViews["SettingsPage"].buttons["SettingsRow.\(row)"].tap()
            let shown = app.descendants(matching: .any)[page]
            XCTAssertTrue(shown.waitForExistence(timeout: 5), "\(row) opens \(page)")
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(shown.waitForNonExistence(timeout: 5), "back from \(page)")
        }
    }

    /// Export builds the archive and hands it to the system share sheet (records 12.1, 12.8).
    @MainActor
    func testExportOpensTheShareSheet() {
        let app = launchFresh()
        let row = app.collectionViews["SettingsPage"].buttons["SettingsRow.export"]
        XCTAssertTrue(row.isEnabled)
        row.tap()

        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 15), "the share sheet")
        XCTAssertFalse(app.staticTexts["Export failed"].exists)
    }

    @MainActor
    func testTheDeveloperPageShowsTheSizeAndDeleteWithTheSwitchOffAndOn() {
        let app = launchFresh()
        openDeveloper(in: app)

        let toggle = developerModeSwitch(in: app)
        XCTAssertEqual(toggle.value as? String, "0", "off on first launch")
        assertShowsSizeAndDelete(in: app)

        setDeveloperMode(true, in: app)
        assertShowsSizeAndDelete(in: app)
    }

    /// Training 9.2.
    @MainActor
    func testCaptureBundlesShowsWithDeveloperModeStartsOnAndIsKeptBetweenLaunches() {
        let app = launchFresh()
        openDeveloper(in: app)
        let bundles = app.switches["CaptureBundlesSwitch"]
        XCTAssertFalse(bundles.exists)
        setDeveloperMode(true, in: app)
        XCTAssertTrue(bundles.waitForExistence(timeout: 5))
        XCTAssertEqual(bundles.label, "Capture bundles")
        XCTAssertEqual(bundles.value as? String, "1", "on until it is switched off")
        bundles.switches.firstMatch.tap()
        XCTAssertEqual(bundles.value as? String, "0")

        app.terminate()
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = nil
        app.launch()
        app.tabBars.buttons["Settings"].tap()
        openDeveloper(in: app)
        XCTAssertEqual(developerModeSwitch(in: app).value as? String, "1")
        XCTAssertEqual(bundles.value as? String, "0", "kept between launches")
    }

    /// No model or food database supplies a licence record yet, and remote estimation is off.
    @MainActor
    func testAboutShowsTheLegalLinesTheMethodAndTheStampAndNoUnsuppliedAttribution() {
        let app = launchFresh()
        app.collectionViews["SettingsPage"].buttons["SettingsRow.about"].tap()
        XCTAssertTrue(app.collectionViews["AboutPage"].waitForExistence(timeout: 5))

        // The copy is what is under test here, so the lines are found by their text.
        let texts = app.staticTexts
        XCTAssertTrue(texts["Not a medical device"].exists)
        XCTAssertTrue(texts["All processing is on-device where possible."].exists)
        XCTAssertFalse(texts.containing(label: "Meal photos are sent").exists)
        XCTAssertTrue(texts.matching(NSPredicate(format: "label BEGINSWITH %@", "The phone outlines the foods")).firstMatch.exists)
        XCTAssertTrue(
            texts.matching(NSPredicate(format: "label MATCHES %@", "Build, [0-9a-f]{7,}(-dirty)?-[0-9]{8}-[0-9]{6}")).firstMatch.exists,
            "the build stamp"
        )
        // The bundled food database carries a record with no licence recorded; no model's record is supplied yet.
        XCTAssertTrue(texts["Food database — licence not recorded"].exists)
        for source in ["CoFID", "AFCD", "USDA", "Open Food Facts", "Nutrition5k", "Food Recognition", "MetaFood3D", "Model — licence not recorded"] {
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

    /// Settings' rows, top to bottom, as their identifiers without the `SettingsRow.` prefix.
    @MainActor
    private func rows(in app: XCUIApplication) -> [String] {
        let list = app.collectionViews["SettingsPage"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        return list.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "SettingsRow."))
            .allElementsBoundByIndex
            .sorted { $0.frame.minY < $1.frame.minY }
            .map { String($0.identifier.dropFirst("SettingsRow.".count)) }
    }

    @MainActor
    private func openDeveloper(in app: XCUIApplication) {
        app.collectionViews["SettingsPage"].buttons["SettingsRow.developer"].tap()
        XCTAssertTrue(developerModeSwitch(in: app).waitForExistence(timeout: 5))
    }

    @MainActor
    private func developerModeSwitch(in app: XCUIApplication) -> XCUIElement {
        app.switches["DeveloperModeSwitch"]
    }

    /// The size of what developer mode collected, the count and size of each kind (training 9.3), and the delete button (4.8).
    @MainActor
    private func assertShowsSizeAndDelete(in app: XCUIApplication) {
        XCTAssertTrue(app.descendants(matching: .any)["CollectedData"].exists)
        for kind in ["notes", "logEntries", "bundles", "weighedRecords"] {
            XCTAssertTrue(app.descendants(matching: .any)["Collected.\(kind)"].exists, kind)
        }
        let delete = app.buttons["DeleteCollectedData"]
        XCTAssertTrue(delete.exists)
        XCTAssertEqual(delete.label, "Delete collected data")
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
