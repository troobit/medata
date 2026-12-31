import XCTest

/// Settings, the Developer page and About (platform 4.4, 4.6, 4.8, 8.1–8.4). Each test starts as a first launch:
/// a Debug build given `MEDATA_RESET_DEFAULTS` clears its settings before it reads them. Rows are found by
/// their identifiers, `SettingsRow.<case>` from `SettingsPage.Row`.
final class SettingsTests: XCTestCase {
    private let rowsWithDeveloperModeOff = [
        "glucose", "capture", "insulin", "remoteEstimation", "foodLookup", "voice", "export", "about", "developer",
    ]
    private let developerRows = ["estimationLog", "benchmark"]
    /// Each row that opens a page, with the identifier that page carries.
    private let pages = [
        ("glucose", "GlucoseSettingsPage"),
        ("capture", "CaptureSettingsPage"),
        ("insulin", "InsulinSettingsPage"),
        ("remoteEstimation", "RemoteEstimationSettingsPage"),
        ("foodLookup", "FoodLookupPage"),
        ("voice", "VoiceSettingsPage"),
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

    /// Estimation 13.13.
    @MainActor
    func testModelWaitShowsOnlyWithDeveloperModeOnStartsAt30SecondsAndIsKeptBetweenLaunches() {
        let app = launchFresh()
        openDeveloper(in: app)
        let wait = app.buttons["ModelWait"]
        XCTAssertFalse(wait.exists)
        setDeveloperMode(true, in: app)
        XCTAssertTrue(wait.waitForExistence(timeout: 5))
        XCTAssertEqual(wait.label, "Model wait, 30 seconds")
        wait.tap()
        for value in ["30 seconds", "1 minute", "2 minutes", "5 minutes", "10 minutes"] {
            XCTAssertTrue(app.buttons[value].waitForExistence(timeout: 5), value)
        }
        app.buttons["5 minutes"].tap()
        XCTAssertTrue(app.buttons["10 minutes"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(wait.label, "Model wait, 5 minutes")

        app.terminate()
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = nil
        app.launch()
        app.tabBars.buttons["Settings"].tap()
        openDeveloper(in: app)
        XCTAssertEqual(wait.label, "Model wait, 5 minutes", "kept between launches")
        setDeveloperMode(false, in: app)
        XCTAssertTrue(wait.waitForNonExistence(timeout: 5))
    }

    /// Lookup 3.3, 3.5, 4.1, 4.2. `Use my location` is left alone, as turning it on asks for the permission. The key is kept
    /// in memory, so the test leaves nothing in the Keychain.
    @MainActor
    func testFoodLookupStartsOffAndKeepsItsSwitchesWaitAndKey() {
        // A simulator where location was refused would show the notice.
        XCUIApplication().resetAuthorizationStatus(for: .location)
        let app = launchFresh(["MEDATA_CAPTURE": "1"])
        let row = app.collectionViews["SettingsPage"].buttons["SettingsRow.foodLookup"]
        row.tap()
        let online = app.switches["OnlineLookupSwitch"]
        let location = app.switches["UseLocationSwitch"]
        let key = app.secureTextFields["FoodDataCentralKey"]
        XCTAssertTrue(online.waitForExistence(timeout: 5))
        XCTAssertEqual(online.value as? String, "0")
        XCTAssertEqual(location.value as? String, "0")
        XCTAssertFalse(location.isEnabled)
        XCTAssertEqual(app.staticTexts["LookupModel"].label, "No remote model set up")
        XCTAssertEqual(key.value as? String, "Key", "empty, so its title shows")
        XCTAssertFalse(app.staticTexts["Location access denied"].exists)

        // Developer mode is off, and the wait shows all the same.
        let wait = app.buttons["OnlineWait"]
        XCTAssertEqual(wait.label, "Online wait, 8 seconds")
        wait.tap()
        for value in ["5 seconds", "8 seconds", "15 seconds", "30 seconds", "1 minute"] {
            XCTAssertTrue(app.buttons[value].waitForExistence(timeout: 5), value)
        }
        app.buttons["30 seconds"].tap()
        XCTAssertTrue(app.buttons["1 minute"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(wait.label, "Online wait, 30 seconds")

        online.switches.firstMatch.tap()
        XCTAssertEqual(online.value as? String, "1")
        XCTAssertTrue(location.isEnabled)
        key.tap()
        key.typeText("a key\n")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(online.waitForNonExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(online.waitForExistence(timeout: 5))
        XCTAssertEqual(online.value as? String, "1")
        XCTAssertEqual(location.value as? String, "0")
        XCTAssertEqual(key.value as? String, "•••••")

        app.terminate()
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = nil
        app.launch()
        app.tabBars.buttons["Settings"].tap()
        row.tap()
        XCTAssertTrue(online.waitForExistence(timeout: 5))
        XCTAssertEqual(online.value as? String, "1", "kept between launches")
        XCTAssertEqual(wait.label, "Online wait, 30 seconds", "kept between launches")
        online.switches.firstMatch.tap()
        XCTAssertFalse(location.isEnabled)
    }

    /// The stub models supply no licence record, and remote estimation is off.
    @MainActor
    func testAboutShowsTheFoodDatabasesSourcesAsRecordedTheLegalLinesTheMethodAndTheStamp() throws {
        struct Database: Decodable {
            struct Record: Decodable { let sources: [Source] }
            struct Source: Decodable { let attribution: String }
            let licence: [Record]
        }
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../Medata/Resources/FoodDatabase.json")
        let sources = try JSONDecoder().decode(Database.self, from: Data(contentsOf: file)).licence.flatMap(\.sources).map(\.attribution)
        XCTAssertFalse(sources.isEmpty)

        let app = launchFresh()
        app.collectionViews["SettingsPage"].buttons["SettingsRow.about"].tap()
        XCTAssertTrue(app.collectionViews["AboutPage"].waitForExistence(timeout: 5))

        // The copy is what is under test here, so the lines are found by their text. The sources are more than
        // a screen, and the page builds only what it shows, so the text is read on the way down.
        var lines: Set<String> = []
        for _ in 0..<8 {
            let shown = Set(app.collectionViews["AboutPage"].staticTexts.allElementsBoundByIndex.map(\.label))
            if shown.isSubset(of: lines) { break }
            lines.formUnion(shown)
            app.swipeUp()
        }
        for source in sources { XCTAssertTrue(lines.contains(source), source) }
        XCTAssertTrue(lines.contains("Not a medical device"))
        XCTAssertTrue(lines.contains("All processing is on-device where possible."))
        XCTAssertFalse(lines.contains { $0.contains("Meal photos are sent") })
        XCTAssertTrue(lines.contains { $0.hasPrefix("The phone outlines the foods") })
        XCTAssertTrue(lines.contains { $0.wholeMatch(of: /Build, [0-9a-f]{7,}(-dirty)?-[0-9]{8}-[0-9]{6}/) != nil }, "the build stamp")
        for source in ["Open Food Facts", "Nutrition5k", "Food Recognition", "licence not recorded"] {
            XCTAssertFalse(lines.contains { $0.contains(source) }, "\(source) was not supplied")
        }
    }

    @MainActor
    private func launchFresh(_ environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = environment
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
        for kind in ["notes", "logEntries", "bundles", "weighedRecords", "spokenRequests"] {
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
