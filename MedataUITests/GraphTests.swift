import XCTest

/// The Graph page (records 11.8, 11.10–11.13). Each test has a data directory of its own. A Debug
/// build given `MEDATA_SEED=graph` writes today's records at launch: a meal, a dose and an intake
/// (in that order, newest first), an activity, twenty `cgm` readings and one `bgl` reading;
/// `graphday` writes a `cgm` reading every five minutes of today, a basal dose and two boluses.
final class GraphTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    @MainActor
    func testTheRangeMenuAndSteppingWithNextAndNowDisabledOnTheCurrentPeriod() {
        let app = launch(seed: nil)
        let range = app.buttons["GraphRange"]
        let (previous, next, now) = (app.buttons["GraphPrevious"], app.buttons["GraphNext"], app.buttons["GraphNow"])
        XCTAssertTrue((range.value as? String ?? "").hasPrefix("Day, "), "the Graph opens on the day")
        XCTAssertGreaterThanOrEqual(range.frame.height, 44)
        XCTAssertEqual(app.segmentedControls.count, 0, "the title is the one control of the range")

        range.tap()
        for name in Self.ranges {
            XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 5), name)
        }
        XCTAssertTrue(app.buttons["Day"].isSelected)
        app.buttons["Day"].tap()

        for name in Self.ranges {
            choose(name, in: app)
            let current = title(in: app)
            XCTAssertFalse(next.isEnabled, "\(name): next is disabled on the current period")
            XCTAssertFalse(now.isEnabled, "\(name): Now is disabled on the current period")

            previous.tap()
            XCTAssertNotEqual(title(in: app), current)
            XCTAssertTrue(next.isEnabled)
            XCTAssertTrue(now.isEnabled)
            let earlier = title(in: app)
            previous.tap()
            XCTAssertNotEqual(title(in: app), earlier)

            next.tap()
            XCTAssertEqual(title(in: app), earlier)
            next.tap()
            // The hours showing move with the clock, so only the others are sure to be the same.
            if !name.hasSuffix("hours") {
                XCTAssertEqual(title(in: app), current)
                XCTAssertFalse(next.isEnabled)
            }

            previous.tap()
            previous.tap()
            now.tap()
            if !name.hasSuffix("hours") {
                XCTAssertEqual(title(in: app), current)
            }
            XCTAssertFalse(now.isEnabled)
        }
    }

    @MainActor
    func testTheOptionsSurviveARelaunch() {
        var app = launch(seed: nil)
        for title in ["Carbs", "Glucose", "Insulin"] {
            XCTAssertEqual(app.buttons["GraphSeries.\(title)"].value as? String, "On", title)
        }

        // A series button and the options sheet change the same choice.
        app.buttons["GraphSeries.Carbs"].tap()
        XCTAssertEqual(app.buttons["GraphSeries.Carbs"].value as? String, "Off")
        openOptions(in: app)
        XCTAssertEqual(option("carbs", in: app).value as? String, "0")
        XCTAssertEqual(option("glucose", in: app).value as? String, "1")
        XCTAssertEqual(option("targetBand", in: app).value as? String, "1")
        let axis = app.segmentedControls["GraphOption.axis"]
        XCTAssertTrue(axis.buttons["Auto"].isSelected)
        XCTAssertFalse(app.descendants(matching: .any)["GraphOption.max"].exists)

        set("insulin", false, in: app)
        set("targetBand", false, in: app)
        axis.buttons["Fixed"].tap()
        XCTAssertTrue(app.staticTexts["Max"].waitForExistence(timeout: 5))
        let maximum = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' mmol/L'")).firstMatch.label
        app.buttons["GraphOptionsClose"].tap()
        XCTAssertEqual(app.buttons["GraphSeries.Insulin"].value as? String, "Off")

        app.terminate()
        app = launch(seed: nil, firstLaunch: false)
        XCTAssertEqual(app.buttons["GraphSeries.Carbs"].value as? String, "Off")
        XCTAssertEqual(app.buttons["GraphSeries.Glucose"].value as? String, "On")
        XCTAssertEqual(app.buttons["GraphSeries.Insulin"].value as? String, "Off")
        openOptions(in: app)
        XCTAssertEqual(option("carbs", in: app).value as? String, "0")
        XCTAssertEqual(option("glucose", in: app).value as? String, "1")
        XCTAssertEqual(option("insulin", in: app).value as? String, "0")
        XCTAssertEqual(option("targetBand", in: app).value as? String, "0")
        XCTAssertTrue(app.segmentedControls["GraphOption.axis"].buttons["Fixed"].isSelected)
        XCTAssertTrue(app.staticTexts[maximum].exists, "the fixed maximum is kept")
    }

    @MainActor
    func testAPeriodWithNoGlucoseSaysSoAndAnEmptyDayListsNothing() {
        let app = launch(seed: "graph")
        showRecords(in: app)
        XCTAssertTrue(dayRow("meal", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["no glucose data"].exists)

        // Yesterday holds nothing: the list is empty and says nothing.
        app.buttons["GraphPrevious"].tap()
        XCTAssertTrue(app.staticTexts["no glucose data"].waitForExistence(timeout: 5))
        XCTAssertEqual(dayRowCount(in: app), 0)
        XCTAssertFalse(app.staticTexts["No records"].exists)

        app.buttons["GraphNow"].tap()
        XCTAssertTrue(app.staticTexts["no glucose data"].waitForNonExistence(timeout: 5))

        choose("Week", in: app)
        app.buttons["GraphPrevious"].tap()
        XCTAssertTrue(app.staticTexts["no glucose data"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testTheChartHasThePageUntilRecordsIsSwitchedOnAndMarksTheLatestReading() {
        let app = launch(seed: "graph")
        let chart = app.otherElements["GraphChart"]
        XCTAssertTrue(chart.waitForExistence(timeout: 5))
        // The seed's last `cgm` reading. The bubble takes the chart's identifier, so it is found by its text.
        let reading = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", #"\d+\.\d · \d\d:\d\d"#)).firstMatch
        XCTAssertTrue(reading.waitForExistence(timeout: 5), "the latest reading is marked")
        XCTAssertEqual(app.buttons["GraphSeries.Records"].value as? String, "Off")
        XCTAssertEqual(dayRowCount(in: app), 0)
        let full = chart.frame.height

        showRecords(in: app)
        XCTAssertTrue(dayRow("meal", in: app).waitForExistence(timeout: 5))
        XCTAssertLessThan(chart.frame.height, full)

        // Only the Day range has the list, and so the button.
        choose("Week", in: app)
        XCTAssertTrue(app.buttons["GraphSeries.Records"].waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testTheMarkStaysWhereItIsDroppedUntilThePeriodChanges() {
        let app = launch(seed: "graphday")
        let chart = app.otherElements["GraphChart"]
        let mark = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", #"\d+\.\d · \d\d:\d\d"#)).firstMatch
        XCTAssertTrue(mark.waitForExistence(timeout: 5))
        let latest = mark.label
        XCTAssertTrue(latest.hasSuffix("23:55"), latest)

        // The second drag starts from where the first one left the mark.
        var labels = [latest]
        for across in [0.6, 0.35] {
            let drop = chart.coordinate(withNormalizedOffset: CGVector(dx: across, dy: 0.5))
            mark.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.1, thenDragTo: drop, withVelocity: .slow, thenHoldForDuration: 0.2)
            XCTAssertEqual(mark.frame.midX, drop.screenPoint.x, accuracy: 3, "the bubble is over the reading at the finger")
            XCTAssertFalse(labels.contains(mark.label), mark.label)
            labels.append(mark.label)
        }

        app.buttons["GraphPrevious"].tap()
        XCTAssertTrue(app.staticTexts["no glucose data"].waitForExistence(timeout: 5))
        app.buttons["GraphNow"].tap()
        XCTAssertTrue(app.staticTexts[latest].waitForExistence(timeout: 5), "a change of period returns it to the latest")
    }

    @MainActor
    func testTheDayListsMealsIntakesAndDosesAndOnlyAMealRowOpensAnything() {
        let app = launch(seed: "graph")
        showRecords(in: app)
        let (meal, dose, intake) = (dayRow("meal", in: app), dayRow("insulin", in: app), dayRow("intake", in: app))
        XCTAssertTrue(meal.waitForExistence(timeout: 5))
        XCTAssertTrue(meal.label.hasPrefix("47 g carbs · ≈ 214 g, "), meal.label)
        XCTAssertTrue(dose.label.hasPrefix("12 U, Bolus, "), dose.label)
        XCTAssertTrue(intake.label.hasPrefix("30 g, manual, "), intake.label)
        XCTAssertEqual(dayRowCount(in: app), 3, "no activity and no glucose reading is listed")
        // Newest first.
        XCTAssertLessThan(meal.frame.minY, dose.frame.minY)
        XCTAssertLessThan(dose.frame.minY, intake.frame.minY)

        // No deletion and no entry (11.13): a tap opens nothing and a swipe reveals nothing.
        app.swipeUp()
        for row in [intake, dose] {
            row.tap()
            XCTAssertFalse(app.entryPage.waitForExistence(timeout: 1))
            row.swipeLeft()
            XCTAssertFalse(app.buttons["Delete"].waitForExistence(timeout: 1))
        }
        XCTAssertEqual(dayRowCount(in: app), 3)
        let controls = NSPredicate(format: "label CONTAINS[c] 'delete' OR label CONTAINS[c] 'select' OR label CONTAINS[c] 'add'")
        XCTAssertEqual(app.buttons.matching(controls).count, 0)

        meal.tap()
        XCTAssertTrue(app.collectionViews["MealDetailPage"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(dayRow("meal", in: app).waitForExistence(timeout: 5))

        choose("Month", in: app)
        XCTAssertTrue(dayRow("meal", in: app).waitForNonExistence(timeout: 5), "only the Day range has the list")
    }

    // MARK: Helpers

    private static let ranges = ["3 hours", "6 hours", "12 hours", "Day", "Week", "Month"]

    /// Chooses a range from the menu on the period's title.
    @MainActor
    private func choose(_ name: String, in app: XCUIApplication) {
        app.buttons["GraphRange"].tap()
        XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 5), name)
        app.buttons[name].tap()
        let chosen = NSPredicate(format: "value BEGINSWITH %@", name + ", ")
        let wait = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chosen, object: app.buttons["GraphRange"])], timeout: 5)
        XCTAssertEqual(wait, .completed, name)
    }

    /// The period as the title gives it.
    @MainActor
    private func title(in app: XCUIApplication) -> String {
        app.buttons["GraphRange"].value as? String ?? ""
    }

    /// Launches on the Graph tab. A first launch clears the stored settings, the options with them.
    @MainActor
    private func launch(seed: String?, firstLaunch: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_SEED"] = seed
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = firstLaunch ? "1" : nil
        app.launch()
        app.tabBars.buttons["Graph"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["GraphPage"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func openOptions(in app: XCUIApplication) {
        app.buttons["GraphOptions"].tap()
        XCTAssertTrue(app.collectionViews["GraphOptionsPage"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func option(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.switches["GraphOption.\(name)"].firstMatch
    }

    /// Taps the row's own switch, not the middle of the row, which holds the label.
    @MainActor
    private func set(_ name: String, _ isOn: Bool, in app: XCUIApplication) {
        let toggle = option(name, in: app)
        toggle.switches.firstMatch.tap()
        let wait = XCTWaiter.wait(
            for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", isOn ? "1" : "0"), object: toggle)],
            timeout: 5
        )
        XCTAssertEqual(wait, .completed, "\(name) is \(isOn ? "on" : "off")")
    }

    /// The Day list is off at every launch.
    @MainActor
    private func showRecords(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["GraphSeries.Records"].waitForExistence(timeout: 5))
        app.buttons["GraphSeries.Records"].tap()
    }

    @MainActor
    private func dayRow(_ type: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "GraphDayRow.\(type)").firstMatch
    }

    @MainActor
    private func dayRowCount(in app: XCUIApplication) -> Int {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'GraphDayRow.'")).count
    }
}
