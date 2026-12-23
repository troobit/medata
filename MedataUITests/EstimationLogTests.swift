import XCTest

/// What developer mode keeps of a capture, on the stub models (training 9.2, 11.1, 12.1).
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

    private func bundles() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: "\(directory)/developer/bundles")) ?? []
    }

    /// Reads again until the query gives the text: the recorder writes after the review shows.
    private func expect(_ text: String, from sql: String, in database: AppDatabase, file: StaticString = #filePath, line: UInt = #line) throws {
        let deadline = Date(timeIntervalSinceNow: 15)
        while try database.text(sql) != text, Date() < deadline { usleep(200_000) }
        XCTAssertEqual(try database.text(sql), text, sql, file: file, line: line)
    }
}
