import XCTest

/// Insulin settings (dosing 10.1, 10.3, 10.4, 11.1, 12.8, 12.9, 14.1). Each test starts as a
/// first launch, so the two seeded scheduled doses are there and both off. The notification
/// centre is a Debug stand-in that starts with the access the test names and answers a request
/// with a refusal, so the denied notice shows that a request was made.
final class InsulinSettingsTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    private static let bands = ["overnight", "breakfast", "lunch", "dinner"]
    private static let activityKinds = ["swim", "water polo", "cycle", "run", "walk", "gym", "other"]

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    // MARK: The rows (10.1, 10.3)

    @MainActor
    func testEveryRowIsPresentInTheDesignsOrder() {
        let app = launch()
        let schedule = { (index: Int) in ["on", "time", "units", "kind", "delete"].map { "Schedule.\(index).\($0)" } }
        let expected = ["bolusProduct", "basalProduct"].map { "InsulinSetting.\($0)" }
            + Self.bands.flatMap { ["InsulinSetting.ratio.\($0)", "InsulinSetting.ratioPer10.\($0)"] }
            + ["InsulinSetting.target"]
            + Self.bands.map { "InsulinSetting.sensitivity.\($0)" }
            + Self.activityKinds.map { "InsulinSetting.reduction.\($0)" }
            + ["lookback", "usualStart", "usualEnd", "usualGrams", "usualClear"].map { "InsulinSetting.\($0)" }
            + schedule(0) + schedule(1)
            + ["ScheduleAdd", "InsulinSetting.interval", "InsulinSetting.repeats"]

        // The list builds its rows as they come into view, so they are read a screen at a time.
        var seen: [String] = []
        let rows = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'InsulinSetting.' OR identifier BEGINSWITH 'Schedule'")
        )
        for _ in 0..<12 {
            let visible = rows.allElementsBoundByIndex
                .map { (name: $0.identifier, frame: $0.frame) }
                .sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
            for row in visible {
                // A stepper's two buttons carry its identifier with a suffix.
                let name = row.name.replacingOccurrences(of: "-Increment", with: "").replacingOccurrences(of: "-Decrement", with: "")
                if !seen.contains(name) { seen.append(name) }
            }
            if seen.last == expected.last { break }
            page(in: app).swipeUp(velocity: .slow)
        }

        XCTAssertEqual(seen, expected)
    }

    @MainActor
    func testARatioRowShowsItsBandAndHoursItsRatioAndTheUnitsPer10Grams() {
        let app = launch()

        XCTAssertTrue(app.staticTexts["Breakfast 06:00–11:00"].exists)
        XCTAssertEqual(value(of: "ratio.breakfast", in: app), "5.0")
        XCTAssertEqual(app.staticTexts["InsulinSetting.ratioPer10.breakfast"].label, "= 2.0 U per 10 g")
        XCTAssertTrue(app.staticTexts["Overnight 00:00–06:00"].exists)
        XCTAssertEqual(value(of: "ratio.overnight", in: app), "10.0")
        XCTAssertEqual(app.staticTexts["InsulinSetting.ratioPer10.overnight"].label, "= 1.0 U per 10 g")

        // 10 g at 8.0 g/U is 1.25 U, shown to a tenth.
        type("8", into: "ratio.breakfast", thenFocus: "ratio.overnight", in: app)
        XCTAssertTrue(waitForValue("8.0", of: "ratio.breakfast", in: app))
        XCTAssertEqual(app.staticTexts["InsulinSetting.ratioPer10.breakfast"].label, "= 1.3 U per 10 g")
    }

    // MARK: Ranges and clearing (10.4, 4.3, 14.1)

    @MainActor
    func testAnOutOfRangeValueIsNotKeptAndTheRowShowsTheValueItHad() {
        let app = launch()

        // A ratio is 1.0 to 60.0 g/U.
        type("70", into: "ratio.breakfast", thenFocus: "ratio.overnight", in: app)
        XCTAssertTrue(waitForValue("5.0", of: "ratio.breakfast", in: app))
        XCTAssertEqual(app.staticTexts["InsulinSetting.ratioPer10.breakfast"].label, "= 2.0 U per 10 g")

        // The target is 4.0 to 10.0 mmol/L.
        type("6.5", into: "target", thenFocus: "sensitivity.overnight", in: app)
        XCTAssertTrue(waitForValue("6.5", of: "target", in: app))
        type("12", into: "target", thenFocus: "sensitivity.overnight", in: app)
        XCTAssertTrue(waitForValue("6.5", of: "target", in: app))

        // A product name is 1 to 40 characters, so it cannot be emptied.
        type("", into: "bolusProduct", thenFocus: "basalProduct", in: app)
        XCTAssertTrue(waitForValue("Fiasp", of: "bolusProduct", in: app))
    }

    @MainActor
    func testTheTargetASensitivityAndTheUsualMealCanBeSetAndCleared() {
        let app = launch()
        reach("target", in: app)
        XCTAssertEqual(value(of: "target", in: app), Self.empty, "absent until set")

        type("6", into: "target", thenFocus: "sensitivity.overnight", in: app)
        XCTAssertTrue(waitForValue("6.0", of: "target", in: app))
        type("2.5", into: "sensitivity.overnight", thenFocus: "sensitivity.breakfast", in: app)
        XCTAssertTrue(waitForValue("2.5", of: "sensitivity.overnight", in: app))
        type("", into: "target", thenFocus: "sensitivity.breakfast", in: app)
        XCTAssertTrue(waitForValue(Self.empty, of: "target", in: app))
        type("", into: "sensitivity.overnight", thenFocus: "sensitivity.breakfast", in: app)
        XCTAssertTrue(waitForValue(Self.empty, of: "sensitivity.overnight", in: app))

        type("0700", into: "usualStart", thenFocus: "usualEnd", in: app)
        XCTAssertTrue(waitForValue("07:00", of: "usualStart", in: app))
        type("9:30", into: "usualEnd", thenFocus: "usualGrams", in: app)
        XCTAssertTrue(waitForValue("09:30", of: "usualEnd", in: app))
        // 1 to 999 g.
        type("1000", into: "usualGrams", thenFocus: "usualStart", in: app)
        XCTAssertTrue(waitForValue(Self.empty, of: "usualGrams", in: app))
        type("40", into: "usualGrams", thenFocus: "usualStart", in: app)
        XCTAssertTrue(waitForValue("40", of: "usualGrams", in: app))

        reach(app.buttons["InsulinSetting.usualClear"], in: app)
        app.buttons["InsulinSetting.usualClear"].tap()
        for name in ["usualStart", "usualEnd", "usualGrams"] {
            XCTAssertTrue(waitForValue(Self.empty, of: name, in: app), name)
        }
    }

    // MARK: Scheduled doses (11.1)

    @MainActor
    func testAScheduledDoseCanBeChangedSwitchedAddedAndDeletedAndAddIsDisabledAtFour() {
        let app = launch()
        let first = app.switches["Schedule.0.on"]
        // High enough that the dose's other rows are on the screen beneath it.
        reach(first, in: app, above: app.frame.height * 0.5)
        XCTAssertEqual(first.label, "07:30 · 15 U basal")
        XCTAssertEqual(first.value as? String, "0", "the seeded doses are off")

        // Changed: its units and its kind.
        app.buttons["Schedule.0.units-Increment"].tap()
        XCTAssertTrue(first.wait(for: \.label, toEqual: "07:30 · 16 U basal", timeout: 5))
        app.segmentedControls["Schedule.0.kind"].buttons["Bolus"].tap()
        XCTAssertTrue(first.wait(for: \.label, toEqual: "07:30 · 16 U bolus", timeout: 5))

        // Switched.
        first.switches.firstMatch.tap()
        XCTAssertTrue(waitForSwitch(first, on: true))
        XCTAssertFalse(app.staticTexts["Notification access denied"].exists, "access is given")

        // Added, up to four.
        let add = app.buttons["ScheduleAdd"]
        reach(add, in: app)
        XCTAssertTrue(add.isEnabled)
        add.tap()
        reach(add, in: app)
        add.tap()
        reach(add, in: app)
        XCTAssertTrue(app.switches["Schedule.3.on"].exists)
        XCTAssertEqual(app.switches["Schedule.3.on"].label, "12:00 · 15 U basal")
        XCTAssertFalse(add.isEnabled, "four is the most")

        // Deleted.
        app.buttons["Schedule.3.delete"].tap()
        XCTAssertTrue(app.switches["Schedule.3.on"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(add.isEnabled)
    }

    // MARK: Notification access (12.8, 12.9)

    @MainActor
    func testAccessIsAskedForWhenADoseIsFirstSwitchedOnAndNotOnOpeningThePage() {
        let app = launch(notifications: "undetermined")
        let first = app.switches["Schedule.0.on"]
        reach(first, in: app)
        // The stand-in refuses any request, so the denied notice would show one made on opening.
        XCTAssertFalse(app.staticTexts["Notification access denied"].waitForExistence(timeout: 2), "nothing is asked on opening")

        first.switches.firstMatch.tap()

        XCTAssertTrue(app.staticTexts["Notification access denied"].waitForExistence(timeout: 5), "the request was made at the switch-on")
        reach(first, in: app)
        XCTAssertTrue(waitForSwitch(first, on: true), "the dose is on whatever the answer")
    }

    @MainActor
    func testWithNotificationsDeniedTheNoticeShowsBesideTheDosesAndADoseCanStillBeSwitchedOn() {
        let app = launch(notifications: "denied")
        let notice = app.staticTexts["Notification access denied"]
        let first = app.switches["Schedule.0.on"]
        reach(first, in: app)

        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Open Settings"].exists)
        XCTAssertLessThanOrEqual(notice.frame.maxY, first.frame.minY, "above the first dose, in its section")

        first.switches.firstMatch.tap()
        XCTAssertTrue(waitForSwitch(first, on: true))
        XCTAssertTrue(notice.exists)
    }

    // MARK: Helpers

    /// What an empty field reads as: its placeholder.
    private static let empty = "–"

    /// A first launch at 17:30 on 25 August 2026, on Insulin settings.
    @MainActor
    private func launch(notifications: String = "granted") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launchEnvironment["MEDATA_NOTIFICATIONS"] = notifications
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 8, day: 25, hour: 17, minute: 30)) ?? .now
        app.launchEnvironment["MEDATA_NOW"] = String(now.timeIntervalSince1970)
        app.launch()
        app.tabBars.buttons["Settings"].tap()
        let row = app.collectionViews["SettingsPage"].buttons["SettingsRow.insulin"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(page(in: app).waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    private func page(in app: XCUIApplication) -> XCUIElement {
        app.collectionViews["InsulinSettingsPage"]
    }

    @MainActor
    private func field(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.textFields["InsulinSetting.\(name)"]
    }

    @MainActor
    private func value(of name: String, in app: XCUIApplication) -> String? {
        field(name, in: app).value as? String
    }

    @MainActor
    private func waitForValue(_ value: String, of name: String, in app: XCUIApplication) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: field(name, in: app))
        return XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
    }

    @MainActor
    private func waitForSwitch(_ toggle: XCUIElement, on: Bool) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", on ? "1" : "0"), object: toggle)
        return XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
    }

    /// Scrolls until the element is between the navigation bar and `limit`, which is the tab bar
    /// unless a caller needs the element clear of the keyboard. Each drag is slow and ends held,
    /// so the list stops where the drag does: a quick one carries on past a narrow span and
    /// the element is never in it.
    @MainActor
    private func reach(_ element: XCUIElement, in app: XCUIApplication, above limit: CGFloat? = nil) {
        let top: CGFloat = 150
        let bottom = limit ?? app.frame.height - 110
        let placed = { element.exists && element.frame.minY > top && element.frame.maxY < bottom }
        // A row that is not built yet is looked for down the list first, then up it.
        var offset: CGFloat = -160
        for step in 0..<70 where !placed() {
            if element.exists, element.frame.height > 0 {
                // Towards the middle of the span, at most 160 points at a time.
                offset = min(max((top + bottom) / 2 - element.frame.midY, -160), 160)
            } else if step == 30 {
                offset = 160
            }
            let start = page(in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: offset)), withVelocity: 400, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(placed(), element.identifier)
    }

    @MainActor
    private func reach(_ name: String, in app: XCUIApplication) {
        reach(field(name, in: app), in: app)
    }

    /// Replaces a field's text, then moves the focus to another field, which is when the value
    /// is stored or refused.
    @MainActor
    private func type(_ text: String, into name: String, thenFocus other: String, in app: XCUIApplication) {
        let target = field(name, in: app)
        // High enough that the rows beside it stay clear of the keyboard.
        reach(target, in: app, above: app.frame.height * 0.45)
        let held = (target.value as? String).map { $0 == Self.empty ? "" : $0 } ?? ""
        // At the trailing edge, where the text is, so the cursor is after it.
        target.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -3, dy: 0)).tap()
        target.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: held.count) + text)
        field(other, in: app).tap()
    }
}
