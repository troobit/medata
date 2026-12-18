import XCTest

/// The Graph page (records 11.8, 11.10–11.13). A Debug build given `MEDATA_RECORDS` starts from an
/// empty database of its own holding the records that JSON names, `ago` minutes before launch.
final class GraphTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: Helpers

    /// Launches on the Graph tab with `records` stored and, unless `reset` is false, no stored settings.
    @MainActor
    private func launch(_ records: String = "[]", reset: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_RECORDS"] = records
        if reset {
            app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        }
        app.launch()
        app.tabBars.buttons["Graph"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["GraphPage"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["GraphChart"].waitForExistence(timeout: 10), "the chart has loaded")
        return app
    }

    @MainActor
    private func wait(for predicate: String, _ argument: CVarArg, on element: Any, _ message: String) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: predicate, argument), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed, message)
    }

    @MainActor
    private func dayRows(in app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'GraphDayRow.'"))
    }

    @MainActor
    private func range(_ name: String, in app: XCUIApplication) {
        app.segmentedControls["GraphRange"].buttons[name].tap()
    }

    // MARK: Range and stepping (11.1, 11.10)

    @MainActor
    func testTheRangeControlStepsAndReturnsWithNextAndTodayDisabledWhileTheCurrentPeriodShows() {
        let app = launch()
        let title = app.staticTexts["GraphPeriod"]
        let previous = app.buttons["GraphPrevious"]
        let next = app.buttons["GraphNext"]
        let today = app.buttons["GraphToday"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let current = title.label
        XCTAssertTrue(previous.isEnabled)
        XCTAssertFalse(next.isEnabled, "no next period while the current one shows")
        XCTAssertFalse(today.isEnabled)

        previous.tap()
        wait(for: "label != %@", current, on: title, "previous shows another day")
        XCTAssertTrue(next.isEnabled)
        XCTAssertTrue(today.isEnabled)
        next.tap()
        wait(for: "label == %@", current, on: title, "next returns")
        wait(for: "enabled == %d", false, on: next, "next is disabled again")
        XCTAssertFalse(today.isEnabled)

        previous.tap()
        previous.tap()
        wait(for: "enabled == %d", true, on: today, "Today is enabled away from the current day")
        today.tap()
        wait(for: "label == %@", current, on: title, "Today returns to the current day")
        XCTAssertFalse(today.isEnabled)

        range("Week", in: app)
        wait(for: "label CONTAINS %@", " – ", on: title, "a week shows its first and last days")
        XCTAssertFalse(next.isEnabled)
        range("Month", in: app)
        wait(for: "label MATCHES %@", "[A-Z][a-z]+ [0-9]{4}", on: title, "a month shows its name and year")
        range("Day", in: app)
        wait(for: "label == %@", current, on: title, "the current month gives today")
    }

    // MARK: Options (11.8)

    @MainActor
    func testTheSeriesButtonsAndTheOptionsAreKeptAcrossARelaunch() {
        var app = launch()
        let carbs = app.buttons["GraphSeries.carbs"]
        let glucose = app.buttons["GraphSeries.glucose"]
        let insulin = app.buttons["GraphSeries.insulin"]
        XCTAssertTrue(carbs.isSelected && glucose.isSelected && insulin.isSelected, "every series is on at first use")

        insulin.tap()
        wait(for: "selected == %d", false, on: insulin, "the button switches insulin off")

        app.buttons["GraphOptions"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["GraphOptionsPage"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.switches["Insulin"].value as? String, "0", "the sheet's switch follows the button")
        XCTAssertEqual(app.switches["Target band"].value as? String, "1")
        app.switches["Carbs"].switches.firstMatch.tap()
        wait(for: "value == %@", "0", on: app.switches["Carbs"], "carbs switched off in the sheet")
        app.segmentedControls["GraphAxis"].buttons["Fixed"].tap()
        let stepper = app.steppers["GraphAxisMax"]
        XCTAssertTrue(stepper.waitForExistence(timeout: 5), "a fixed axis offers its maximum")
        XCTAssertTrue(app.staticTexts["Max 10 mmol/L"].exists, "the fixed axis starts at the automatic one")
        app.buttons["GraphAxisMax-Increment"].tap()
        app.buttons["GraphAxisMax-Increment"].tap()
        XCTAssertTrue(app.staticTexts["Max 12 mmol/L"].waitForExistence(timeout: 5))
        app.buttons["GraphOptionsClose"].tap()
        wait(for: "selected == %d", false, on: carbs, "the button follows the sheet's switch")

        app.terminate()
        app = launch(reset: false)
        XCTAssertFalse(app.buttons["GraphSeries.carbs"].isSelected)
        XCTAssertTrue(app.buttons["GraphSeries.glucose"].isSelected)
        XCTAssertFalse(app.buttons["GraphSeries.insulin"].isSelected)
        app.buttons["GraphOptions"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["GraphOptionsPage"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.switches["Carbs"].value as? String, "0")
        XCTAssertEqual(app.switches["Glucose"].value as? String, "1")
        XCTAssertTrue(app.segmentedControls["GraphAxis"].buttons["Fixed"].isSelected)
        XCTAssertTrue(app.staticTexts["Max 12 mmol/L"].exists)
    }

    // MARK: No glucose (11.11)

    @MainActor
    func testAPeriodWithNoGlucoseReadingSaysSo() {
        var app = launch(#"[{"type": "intake", "ago": 5, "value": 30, "mark": "manual"}]"#)
        let label = app.staticTexts["GraphNoGlucose"]
        XCTAssertTrue(label.waitForExistence(timeout: 5))
        XCTAssertEqual(label.label, "no glucose data")

        app.terminate()
        app = launch(#"[{"type": "cgm", "ago": 5, "value": 6.2, "mark": "libre"}]"#)
        XCTAssertFalse(app.staticTexts["GraphNoGlucose"].exists)
    }

    // MARK: Day list (11.12, 11.13)

    @MainActor
    func testTheDayListHoldsTheDaysMealsIntakesAndDosesAndOnlyAMealOpens() {
        let app = launch("""
            [{"type": "activity", "ago": 5, "value": 30, "kind": "walk", "mark": "manual"},
             {"type": "meal", "ago": 10, "value": 47, "detail": {"plate_g": 214}},
             {"type": "bgl", "ago": 15, "value": 6.2, "mark": "manual"},
             {"type": "intake", "ago": 20, "value": 30, "mark": "manual"},
             {"type": "insulin", "ago": 30, "value": 6, "kind": "bolus", "mark": "manual"}]
            """)
        let rows = dayRows(in: app)
        wait(for: "count == %d", 3, on: rows, "a meal, an intake and a dose")
        let shown = rows.allElementsBoundByIndex.sorted { $0.frame.minY < $1.frame.minY }
        for (row, line) in zip(shown, ["47 g carbs", "30 g · manual", "6 U · Bolus"]) {
            XCTAssertTrue(row.label.contains(line), "\(row.label) holds \(line), newest first")
        }
        XCTAssertFalse(app.descendants(matching: .any)["GraphDayListEmpty"].exists)

        // An intake or a dose opens nothing, and no row can be deleted.
        shown[1].tap()
        XCTAssertFalse(app.entryPage.waitForExistence(timeout: 2), "an intake opens no editor")
        shown[2].swipeLeft()
        XCTAssertFalse(app.buttons["Delete"].waitForExistence(timeout: 2), "a row has no swipe action")

        shown[0].tap()
        XCTAssertTrue(app.staticTexts["MealDetailPage"].waitForExistence(timeout: 5), "a meal opens meal detail")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["GraphPage"].waitForExistence(timeout: 5))

        range("Week", in: app)
        wait(for: "count == %d", 0, on: dayRows(in: app), "the list is for the Day range only")
        XCTAssertFalse(app.descendants(matching: .any)["GraphDayListEmpty"].exists)
    }

    @MainActor
    func testADayWithNoMealIntakeOrDoseShowsNoRecords() {
        let app = launch(#"[{"type": "cgm", "ago": 5, "value": 6.2, "mark": "libre"}]"#)
        let empty = app.descendants(matching: .any)["GraphDayListEmpty"]
        XCTAssertTrue(empty.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No records"].exists)
    }

    /// The Graph has no control that deletes or enters a record (11.13).
    @MainActor
    func testTheGraphOffersNoDeletionAndNoEntry() {
        let app = launch(#"[{"type": "intake", "ago": 5, "value": 30, "mark": "manual"}]"#)
        let labels = app.buttons.allElementsBoundByIndex.map(\.label)
        for word in ["Delete", "Select", "Add", "Edit", "Save"] {
            XCTAssertFalse(labels.contains { $0.contains(word) }, "\(word) in \(labels)")
        }
    }
}
