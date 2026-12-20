import XCTest

/// Home (glucose 10.1–10.7) and the glucose value in its status colour on Records' rows (9.4).
/// Each test has a data directory of its own. A Debug build given `MEDATA_SEED=home` writes `cgm`
/// readings for the 20 minutes up to 2 minutes before launch, rising from 5.0 to 7.0 mmol/L, so
/// the current glucose is 7.0, in range, with a rising-slowly trend.
final class HomeTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"
    /// Home's four buttons, with the entry mode each opens.
    private let grid = [("Carbs", "intake"), ("Insulin", "insulin"), ("Glucose", "glucose"), ("Activity", "activity")]

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    @MainActor
    func testWithNoReadingHomeShowsADashAndTheGridOnly() {
        let app = launch(seed: nil)
        let glucose = app.buttons["HomeGlucose"]
        XCTAssertTrue(glucose.waitForExistence(timeout: 10))
        XCTAssertEqual(glucose.label, "—", "no age, provenance, arrow or other copy")
        assertHomeHoldsOnlyTheGlucoseAndTheGrid(in: app)
    }

    @MainActor
    func testWithAReadingHomeShowsValueAgeProvenanceAndArrow() {
        let app = launch(seed: "home")
        let glucose = app.buttons["HomeGlucose"]
        XCTAssertTrue(glucose.waitForExistence(timeout: 10))
        let label = glucose.label
        for part in ["7.0", "minutes", "cgm", "Rising slowly"] {
            XCTAssertTrue(label.contains(part), "\(part) in \(label)")
        }
        XCTAssertGreaterThan(glucose.statusHues()[.green] ?? 0, 50, "7.0 is in range, so green")
        XCTAssertNil(glucose.statusHues()[.amber])
        XCTAssertLessThan(glucose.frame.minY, app.buttons["HomeEntry.Carbs"].frame.minY, "the glucose is above the grid")
        assertHomeHoldsOnlyTheGlucoseAndTheGrid(in: app)
    }

    @MainActor
    func testEachGridButtonOpensItsEntryMode() {
        let app = launch(seed: nil)
        for (title, mode) in grid {
            let button = app.buttons["HomeEntry.\(title)"]
            XCTAssertTrue(button.waitForExistence(timeout: 10), title)
            XCTAssertEqual(button.label, title)
            button.tap()
            app.expect(.entry(mode), after: title)
            app.close(.entry(mode))
        }
    }

    @MainActor
    func testTappingTheGlucoseSelectsTheGraph() {
        let app = launch(seed: "home")
        let glucose = app.buttons["HomeGlucose"]
        XCTAssertTrue(glucose.waitForExistence(timeout: 10))
        glucose.tap()
        app.expect(.graph, after: "tapping the glucose")
    }

    /// A glucose row's value is in its status colour; a run's is in none (9.4). The `timeline`
    /// set's readings are all in range.
    @MainActor
    func testARecordsGlucoseRowIsInItsStatusColourAndARunIsNot() {
        let app = launch(seed: "timeline")
        app.tabBars.buttons["Records"].tap()
        let reading = app.descendants(matching: .any).matching(identifier: "RecordRow.bgl")
            .matching(NSPredicate(format: "label == %@", "6.2 mmol/L, bgl, 25 Aug 2026, 11:00")).firstMatch
        let run = app.descendants(matching: .any).matching(identifier: "RecordRow.run").firstMatch
        XCTAssertTrue(reading.waitForExistence(timeout: 10))
        XCTAssertTrue(run.exists)

        // The row's symbol has its own colour, so it is left out.
        let readingHues = reading.statusHues(skippingLeading: 32)
        XCTAssertGreaterThan(readingHues[.green] ?? 0, 50, "6.2 is in range, so green: \(readingHues)")
        XCTAssertEqual(run.statusHues(skippingLeading: 32), [:], "a run's value has no status colour")
    }

    // MARK: Helpers

    @MainActor
    private func launch(seed: String?) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_SEED"] = seed
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 10))
        return app
    }

    /// Home holds the glucose and the four buttons, and nothing else: no chart, total, source
    /// state or summary (10.7).
    @MainActor
    private func assertHomeHoldsOnlyTheGlucoseAndTheGrid(in app: XCUIApplication) {
        let home = app.descendants(matching: .any)["HomePage"]
        let buttons = home.buttons.allElementsBoundByIndex
        XCTAssertEqual(buttons.map(\.identifier).sorted(), (["HomeGlucose"] + grid.map { "HomeEntry.\($0.0)" }).sorted())
        let frames = buttons.map(\.frame)
        let outside = home.descendants(matching: .any).allElementsBoundByIndex.filter { element in
            ![.button, .scrollView, .other].contains(element.elementType) && !frames.contains { $0.contains(element.frame) }
        }
        XCTAssertEqual(outside.map(\.debugDescription), [], "nothing outside the buttons")
    }
}
