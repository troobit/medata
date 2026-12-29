import XCTest

/// What developer mode keeps of a capture, and the Estimation log, on the stub models (training 9.2
/// to 9.4, 11.1, 12.1, 12.5 to 12.7).
final class EstimationLogTests: MealTestCase {
    private static let developerMode = ["-developerMode", "YES"]

    @MainActor
    func testACaptureWritesItsLogEntryAndItsBundleAndRecordTiesThemToTheMeal() throws {
        let app = try launch(arguments: Self.developerMode)
        capture(in: app)
        let database = try database()
        try expect("written", from: "SELECT bundle FROM estimation_log", in: database)
        XCTAssertEqual(try database.rows(in: "estimation_log"), 1)
        XCTAssertEqual(try database.rows(in: "bundle"), 1)
        XCTAssertNil(try database.text("SELECT meal FROM estimation_log"))
        let attempt = try XCTUnwrap(try database.text("SELECT attempt FROM estimation_log"))
        XCTAssertEqual(bundles(), ["\(attempt).medatabundle"])

        record(in: app).tap()
        expectCoverClosed(in: app)
        XCTAssertEqual(try database.text("SELECT id FROM event WHERE type = 'meal'"), attempt)
        XCTAssertEqual(try database.text("SELECT meal FROM estimation_log"), attempt)
    }

    @MainActor
    func testWithDeveloperModeOffACaptureWritesNeither() throws {
        let app = try launch()
        capture(in: app)
        recordAndOpenDetail(in: app)
        let database = try database()
        XCTAssertEqual(try database.rows(in: "event"), 1)
        XCTAssertEqual(try database.rows(in: "estimation_log"), 0)
        XCTAssertEqual(bundles(), [])
    }

    /// Training 9.3 and 9.4, through the stores the app registers with developer mode.
    @MainActor
    func testTheDeveloperPageCountsWhatACaptureLeftAndDeletesItWithoutTheMeal() throws {
        let app = try launch(arguments: Self.developerMode)
        capture(in: app)
        try expect("written", from: "SELECT bundle FROM estimation_log", in: database())
        record(in: app).tap()
        _ = mealRow(in: app)
        app.tabBars.buttons["Settings"].tap()
        app.collectionViews["SettingsPage"].buttons["SettingsRow.developer"].tap()
        func row(_ kind: String) -> XCUIElement { app.staticTexts["Collected.\(kind)"] }
        expect(row("logEntries"), toMatch: "Estimation log entries, 1 · [1-9].*")
        expect(row("bundles"), toMatch: "Capture bundles, 1 · [1-9].*")
        expect(row("notes"), toMatch: "Notes, 0 · 0.*")
        expect(row("weighedRecords"), toMatch: "Weighed records, 0 · 0.*")
        attachScreenshot(of: app, named: "Developer")

        app.buttons["DeleteCollectedData"].tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Delete collected data' AND identifier != 'DeleteCollectedData'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        expect(row("logEntries"), toMatch: "Estimation log entries, 0 · 0.*")
        expect(row("bundles"), toMatch: "Capture bundles, 0 · 0.*")
        XCTAssertEqual(bundles(), [])
        XCTAssertEqual(try database().rows(in: "event"), 1)
        XCTAssertFalse(mealFolders().isEmpty)
    }

    /// Training 11.8 to 11.10: the app is ended while an estimate runs, and opened again.
    @MainActor
    func testAnEstimateTheAppsEndCutShortHasItsBundleAndItsEntryAtTheNextLaunch() throws {
        var app = try launch("slow", arguments: Self.developerMode)
        enabledShutter(in: app).tap()
        let started = Date(timeIntervalSinceNow: 15)
        func mark() -> String? {
            files("inputs").first { $0.hasSuffix(".stage") }.flatMap { try? String(contentsOfFile: "\(directory)/developer/inputs/\($0)", encoding: .utf8) }
        }
        while mark() != "volume.prepare", Date() < started { usleep(50_000) }
        XCTAssertEqual(mark(), "volume.prepare")
        app.terminate()
        let input = try XCTUnwrap(files("inputs").first { $0.hasSuffix(".medatabundle") })
        XCTAssertEqual(try database().rows(in: "estimation_log"), 0)

        app = try launch(arguments: Self.developerMode)
        try expect("written", from: "SELECT bundle FROM estimation_log", in: database())
        XCTAssertEqual(try database().text("SELECT json_extract(entry, '$.error') FROM estimation_log"), "interrupted.volume.prepare")
        XCTAssertEqual(bundles(), [input])
        XCTAssertEqual(files("inputs"), [])
    }

    // MARK: the Estimation log

    @MainActor
    func testTheLogListsEachAttemptNewestFirstAndOpensItWithNothingToEditOrDelete() throws {
        var app = try launch(arguments: Self.developerMode)
        app.buttons["CaptureClose"].tap()
        openLog(in: app)
        XCTAssertTrue(app.staticTexts["No estimates"].waitForExistence(timeout: 5))

        // Under the capture surface the page stays, and has the attempt when it shows again.
        try openCapture(in: app)
        capture(in: app)
        menuItem("Discard", in: app).tap()
        expectCoverClosed(in: app)
        let rows = app.buttons.matching(identifier: "EstimationLogRow")
        expect(rows.firstMatch, toMatch: Self.estimateRow)
        XCTAssertFalse(app.staticTexts["No estimates"].exists)
        app.terminate()

        app = try launch("refuse-noScale", arguments: Self.developerMode)
        enabledShutter(in: app).tap()
        XCTAssertTrue(app.buttons["RefusalCancel"].waitForExistence(timeout: 20))
        app.buttons["RefusalCancel"].tap()
        app.buttons["CaptureClose"].tap()
        openLog(in: app)
        let shown = app.buttons.matching(identifier: "EstimationLogRow")
        // The refusal is the newer, and has no total.
        expect(shown.element(boundBy: 0), toMatch: "Refusal, [0-9]{1,2} [A-Z][a-z]+ [0-9]{4}, [0-9]{2}:[0-9]{2}")
        expect(shown.element(boundBy: 1), toMatch: Self.estimateRow)
        XCTAssertEqual(shown.count, 2)
        assertOffersNoChange(in: app)
        shown.element(boundBy: 0).swipeLeft()
        XCTAssertFalse(app.buttons["Delete"].exists)
        // A swipe over a row with no actions can count as a tap on it.
        if app.collectionViews["EstimationLogEntryPage"].waitForExistence(timeout: 2) { app.navigationBars.buttons.firstMatch.tap() }

        shown.element(boundBy: 1).tap()
        let page = app.collectionViews["EstimationLogEntryPage"]
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        expect(app.staticTexts["EntryRow.result"], toMatch: "Result, estimate")
        expect(app.staticTexts["EntryRow.carbohydrate"], toMatch: "Carbohydrate, [0-9.]+")
        assertOffersNoChange(in: app)
        attachScreenshot(of: app, named: "Estimation log entry")
        // Each shape model has one row, with its result and time.
        for (index, model) in ["Reconstruction", "Depth completion"].enumerated() {
            let row = app.staticTexts["EntryRow.shapeModels.\(index)"]
            for _ in 0..<12 where !row.exists { page.swipeUp(velocity: .slow) }
            expect(row, toMatch: "\(model), Answered, [0-9]+ ms")
        }
        attachScreenshot(of: app, named: "Estimation log shape models")
        // The last member: no remote model was asked.
        let last = app.staticTexts["EntryRow.remote"]
        for _ in 0..<12 where !last.exists { page.swipeUp(velocity: .fast) }
        expect(last, toMatch: "Remote, none")
        XCTAssertEqual(try database().rows(in: "estimation_log"), 2)
    }

    /// `Estimate, 25 Aug 2026, 14:32, 47 g`.
    private static let estimateRow = "Estimate, [0-9]{1,2} [A-Z][a-z]+ [0-9]{4}, [0-9]{2}:[0-9]{2}, [0-9]+ g"

    @MainActor
    private func openLog(in app: XCUIApplication) {
        expectCoverClosed(in: app)
        app.tabBars.buttons["Settings"].tap()
        let row = app.collectionViews["SettingsPage"].buttons["SettingsRow.estimationLog"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["EstimationLogPage"].waitForExistence(timeout: 5))
    }

    /// The page's bar has the way back and nothing else (12.7).
    @MainActor
    private func assertOffersNoChange(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(app.navigationBars.buttons.count, 1, file: file, line: line)
        for name in ["Edit", "Delete", "Select"] {
            XCTAssertFalse(app.buttons[name].exists, name, file: file, line: line)
        }
    }

    private func bundles() -> [String] { files("bundles") }

    private func files(_ folder: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: "\(directory)/developer/\(folder)")) ?? []
    }

    /// Reads again until the query gives the text: the recorder writes after the review shows.
    private func expect(_ text: String, from sql: String, in database: AppDatabase, file: StaticString = #filePath, line: UInt = #line) throws {
        let deadline = Date(timeIntervalSinceNow: 15)
        while try database.text(sql) != text, Date() < deadline { usleep(200_000) }
        XCTAssertEqual(try database.text(sql), text, sql, file: file, line: line)
    }
}
