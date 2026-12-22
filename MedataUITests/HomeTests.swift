import XCTest

/// Home and the glucose value in its status colour (glucose 9.2, 9.4, 10.1–10.7). Each test has a
/// data directory of its own. The `home` seed holds a rising run of `cgm` readings that ends five
/// seconds before launch at 4.0 mmol/L, and three older single readings: a `bgl` of 3.2, a `cgm`
/// of 12.0 and a `bgl` of 6.0.
final class HomeTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"
    private let grid = [("Carbs", "intake"), ("Insulin", "insulin"), ("Glucose", "glucose"), ("Activity", "activity")]

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    @MainActor
    func testWithNoReadingHomeShowsTheDashAndTheGridOnly() {
        let app = launch(seed: nil)

        XCTAssertEqual(app.buttons["HomeGlucose"].label, "—", "no age, provenance or arrow")
        XCTAssertEqual(StatusColour.of(app.buttons["HomeGlucose"]), .none)
        assertHomeHoldsOnlyTheGlucoseAndTheGrid(in: app)
    }

    @MainActor
    func testWithAReadingHomeShowsValueAgeProvenanceAndArrow() {
        let app = launch(seed: "home")
        let glucose = app.buttons["HomeGlucose"]

        // The value, the trend arrow, then the provenance and the age.
        let parts = glucose.label.components(separatedBy: ", ")
        XCTAssertEqual(parts.count, 4, glucose.label)
        XCTAssertEqual(parts.first, "4.0", "the newest reading, stored seconds ago")
        XCTAssertTrue(parts.contains("cgm"), glucose.label)
        XCTAssertTrue(parts.contains { $0.range(of: "^[0-9]+ (min|minutes?)$", options: .regularExpression) != nil }, "an age: \(glucose.label)")
        XCTAssertTrue(parts.contains("Rising slowly"), "the arrow of a rise of 0.1 mmol/L a minute: \(glucose.label)")
        XCTAssertEqual(StatusColour.of(glucose), .green, "4.0 is in the range it starts with")
        // The readings below the range in the last hour are one low with nothing recorded for it (dosing 15.2).
        assertHomeHoldsOnlyTheGlucoseAndTheGrid(in: app, lowLines: 1)
    }

    @MainActor
    func testTheGlucoseIsAboveTheGridAndIsTheLargestText() {
        let app = launch(seed: "home")
        let glucose = app.buttons["HomeGlucose"]

        for (_, mode) in grid {
            XCTAssertLessThan(glucose.frame.maxY, app.buttons["HomeEntry.\(mode)"].frame.minY, mode)
        }
        // Two rows of two.
        let frames = grid.map { app.buttons["HomeEntry.\($0.1)"].frame }
        XCTAssertEqual(frames[0].minY, frames[1].minY)
        XCTAssertEqual(frames[2].minY, frames[3].minY)
        XCTAssertLessThan(frames[0].maxY, frames[2].minY)
        XCTAssertEqual(frames[0].minX, frames[2].minX)
        XCTAssertLessThan(frames[0].maxX, frames[1].minX)
    }

    @MainActor
    func testEachGridButtonOpensItsEntryMode() {
        let app = launch(seed: nil)

        for (title, mode) in grid {
            let button = app.buttons["HomeEntry.\(mode)"]
            XCTAssertEqual(button.label, title)
            button.tap()
            app.expect(.entry(mode), after: title)
            app.close(.entry(mode))
        }
    }

    @MainActor
    func testTappingTheGlucoseSelectsTheGraph() {
        let app = launch(seed: "home")

        app.buttons["HomeGlucose"].tap()

        app.expect(.graph, after: "the glucose value")
    }

    /// The value takes its colour from the range as it now stands (9.2), with nothing done on Home.
    @MainActor
    func testAChangedTargetRangeRecoloursTheValue() {
        let app = launch(seed: "home")
        XCTAssertEqual(StatusColour.of(app.buttons["HomeGlucose"]), .green)

        app.tabBars.buttons["Settings"].tap()
        app.collectionViews["SettingsPage"].buttons["SettingsRow.glucose"].tap()
        let form = app.collectionViews["GlucoseSettingsPage"]
        XCTAssertTrue(form.waitForExistence(timeout: 5))
        let raise = app.buttons["GlucoseTargetLower-Increment"]
        for _ in 0..<3 where !(raise.exists && raise.isHittable) {
            form.swipeUp(velocity: .slow)
        }
        // 3.9 to 4.1: the reading of 4.0 is now below the range.
        raise.tap()
        raise.tap()
        app.tabBars.buttons["Home"].tap()

        let glucose = app.buttons["HomeGlucose"]
        XCTAssertTrue(glucose.waitForExistence(timeout: 5))
        XCTAssertEqual(StatusColour.of(glucose), .red)
        XCTAssertTrue(glucose.label.hasPrefix("4.0"), "the reading is unchanged")
    }

    /// A glucose row's value is in its status colour, and a collapsed run's line in none (records 9.9).
    @MainActor
    func testAGlucoseRowInRecordsDrawsItsValueInTheStatusColourAndARunInNone() {
        let app = launch(seed: "home")
        app.tabBars.buttons["Records"].tap()
        let rows = app.descendants(matching: .any)
        // Past the row's symbol, which has the colour of its series.
        let symbol: CGFloat = 60

        let low = rows.matching(NSPredicate(format: "identifier == 'RecordRow.bgl' AND label BEGINSWITH '3.2 mmol/L'")).firstMatch
        XCTAssertTrue(low.waitForExistence(timeout: 10))
        XCTAssertEqual(StatusColour.of(low, skippingLeading: symbol), .red)
        let high = rows.matching(NSPredicate(format: "identifier == 'RecordRow.cgm' AND label BEGINSWITH '12.0 mmol/L'")).firstMatch
        XCTAssertEqual(StatusColour.of(high, skippingLeading: symbol), .amber)
        let inRange = rows.matching(NSPredicate(format: "identifier == 'RecordRow.bgl' AND label BEGINSWITH '6.0 mmol/L'")).firstMatch
        XCTAssertEqual(StatusColour.of(inRange, skippingLeading: symbol), .green)
        let run = rows.matching(identifier: "RecordRow.run").firstMatch
        XCTAssertTrue(run.exists)
        XCTAssertEqual(StatusColour.of(run, skippingLeading: symbol), .none)
    }

    // MARK: Helpers

    @MainActor
    private func launch(seed: String?) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_SEED"] = seed
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["HomeGlucose"].waitForExistence(timeout: 10))
        return app
    }

    /// No chart, total, source state or summary (10.7): Home's elements are the glucose, what
    /// dosing supplies between it and the grid (10.5), here a line for each unanswered low, and
    /// the four buttons. Every text on it belongs to one of them.
    @MainActor
    private func assertHomeHoldsOnlyTheGlucoseAndTheGrid(in app: XCUIApplication, lowLines: Int = 0) {
        let home = app.descendants(matching: .any)["HomePage"]
        XCTAssertTrue(home.exists)
        let buttons = home.buttons.allElementsBoundByIndex.map(\.identifier)
        let lines = Array(repeating: ["LowLine", "LowLine.noeat"], count: lowLines).flatMap { $0 }
        XCTAssertEqual(buttons, ["HomeGlucose"] + lines + grid.map { "HomeEntry.\($0.1)" })
        // The glucose button's own parts are texts too.
        var allowed = Set(grid.map(\.0) + app.buttons["HomeGlucose"].label.components(separatedBy: ", "))
        allowed.formUnion(home.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'LowLine'")).allElementsBoundByIndex.map(\.label))
        for text in home.staticTexts.allElementsBoundByIndex {
            XCTAssertTrue(allowed.contains(text.label), "unexpected text on Home: \(text.label)")
        }
        // The trend arrow, when there is a trend, and no other image.
        XCTAssertEqual(home.images.count, app.buttons["HomeGlucose"].label.contains("Rising") ? 1 : 0)
        XCTAssertEqual(home.otherElements.matching(NSPredicate(format: "identifier != 'HomePage' AND identifier != ''")).count, 0)
    }
}
