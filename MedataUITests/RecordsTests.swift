import XCTest

/// The Records page (records 9.1–9.7, 8.1, 8.5). A Debug build given `MEDATA_RECORDS` starts from
/// an empty database of its own holding the records that JSON names, `ago` minutes before launch,
/// so a test can show readings and meals that cannot be typed by hand.
final class RecordsTests: XCTestCase {
    /// One record of each type, newest first, with the value line each row shows.
    private let everyType: [(record: String, line: String)] = [
        (#"{"type": "activity", "ago": 5, "value": 45, "kind": "walk", "mark": "manual"}"#, "Walk 45 min"),
        (#"{"type": "meal", "ago": 10, "value": 47, "detail": {"plate_g": 214}}"#, "47 g carbs · ≈ 214 g"),
        (#"{"type": "cgm", "ago": 15, "value": 7.0, "mark": "libre"}"#, "7.0 mmol/L · cgm"),
        (#"{"type": "intake", "ago": 20, "value": 30, "mark": "manual"}"#, "30 g · manual"),
        (#"{"type": "intake", "ago": 25, "value": 17, "mark": "quick add", "detail": {"alcohol_std": 2.2}}"#, "17 g · 2.2 std · quick add"),
        (#"{"type": "insulin", "ago": 30, "value": 12, "kind": "bolus", "mark": "manual"}"#, "12 U · Bolus"),
        (#"{"type": "bgl", "ago": 35, "value": 6.2, "mark": "manual"}"#, "6.2 mmol/L · bgl"),
        (#"{"type": "cgm", "ago": 40, "value": 5.5, "mark": "libre"}, {"type": "cgm", "ago": 41, "value": 5.6, "mark": "libre"}, {"type": "cgm", "ago": 42, "value": 5.7, "mark": "libre"}"#, "cgm · 3 readings"),
    ]

    override func setUp() {
        continueAfterFailure = false
    }

    private var everyTypeJSON: String {
        "[" + everyType.map(\.record).joined(separator: ", ") + "]"
    }

    // MARK: Helpers

    /// Launches on the Records tab with `records` stored and, unless `reset` is false, no stored
    /// settings.
    @MainActor
    private func launch(_ records: String, reset: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_RECORDS"] = records
        if reset {
            app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        }
        app.launch()
        app.tabBars.buttons["Records"].tap()
        XCTAssertTrue(app.recordsPage.waitForExistence(timeout: 10))
        return app
    }

    /// The rows whose identifier starts with `prefix`: `RecordRow.` for every row, or
    /// `RecordRow.event`, `RecordRow.reading` or `RecordRow.run`.
    @MainActor
    private func rows(_ prefix: String = "RecordRow.", in app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
    }

    /// The rows on screen, top to bottom.
    @MainActor
    private func rowsInOrder(in app: XCUIApplication) -> [XCUIElement] {
        XCTAssertTrue(rows(in: app).firstMatch.waitForExistence(timeout: 5), "rows are shown")
        return rows(in: app).allElementsBoundByIndex.sorted { $0.frame.minY < $1.frame.minY }
    }

    /// The row whose label holds `line`.
    @MainActor
    private func row(holding line: String, in app: XCUIApplication) -> XCUIElement {
        rows(in: app).matching(NSPredicate(format: "label CONTAINS %@", line)).firstMatch
    }

    @MainActor
    private func wait(for predicate: String, _ argument: CVarArg, on element: Any, _ message: String) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: predicate, argument), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed, message)
    }

    @MainActor
    private func expectRowCount(_ count: Int, _ prefix: String, in app: XCUIApplication, _ message: String) {
        wait(for: "count == %d", count, on: rows(prefix, in: app), message)
    }

    /// Switches one item of the filter menu, once the menu has stopped opening: a tap during its
    /// animation can land on another item.
    @MainActor
    private func toggleFilter(_ item: String, in app: XCUIApplication) {
        app.buttons["RecordsFilter"].tap()
        let menuItem = app.buttons[item]
        XCTAssertTrue(menuItem.waitForExistence(timeout: 5), "the filter menu lists \(item)")
        var frame = menuItem.frame
        for _ in 0 ..< 20 {
            usleep(100_000)
            if menuItem.frame == frame { break }
            frame = menuItem.frame
        }
        menuItem.tap()
    }

    // MARK: Rows (9.1, 9.3)

    @MainActor
    func testEachTypesRowShowsItsValueLineAndItsDateAndTimeNewestFirst() {
        let app = launch(everyTypeJSON)
        let shown = rowsInOrder(in: app)
        XCTAssertEqual(shown.count, everyType.count, shown.map(\.label).description)
        for (row, expected) in zip(shown, everyType) {
            XCTAssertTrue(row.label.contains(expected.line), "\(row.label) holds \(expected.line)")
            XCTAssertNotNil(row.label.range(of: #"[0-9]{1,2} [A-Z][a-z]{2} [0-9]{4}, [0-9]{2}:[0-9]{2}"#, options: .regularExpression), row.label)
        }
        XCTAssertNotNil(shown.last?.label.range(of: #"[0-9]{2}:[0-9]{2} – [0-9]{2}:[0-9]{2}"#, options: .regularExpression), "the run's first and last times")
    }

    // MARK: Filter (9.2)

    @MainActor
    func testTheFilterIsKeptAcrossARelaunchAndChangesTheControl() {
        var app = launch(everyTypeJSON)
        let filter = app.buttons["RecordsFilter"]
        XCTAssertEqual(filter.label, "Filter", "every type is on at first use")
        XCTAssertTrue(rows("RecordRow.run", in: app).firstMatch.waitForExistence(timeout: 5))

        toggleFilter("cgm", in: app)
        wait(for: "label == %@", "Filtered", on: app.buttons["RecordsFilter"], "the control shows that a type is off")
        expectRowCount(0, "RecordRow.run", in: app, "no run while cgm is off")
        XCTAssertFalse(row(holding: "· cgm", in: app).exists)

        app.terminate()
        app = launch(everyTypeJSON, reset: false)
        XCTAssertTrue(row(holding: "Walk 45 min", in: app).waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["RecordsFilter"].label, "Filtered", "kept across a relaunch")
        XCTAssertEqual(rows("RecordRow.run", in: app).count, 0)

        toggleFilter("cgm", in: app)
        XCTAssertTrue(rows("RecordRow.run", in: app).firstMatch.waitForExistence(timeout: 5))
        wait(for: "label == %@", "Filter", on: app.buttons["RecordsFilter"], "every type is on again")
    }

    // MARK: Runs (9.4)

    @MainActor
    func testARunOpensAndCloses() {
        let app = launch(everyTypeJSON)
        let run = rows("RecordRow.run", in: app).firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 5))
        expectRowCount(2, "RecordRow.reading", in: app, "the lone cgm reading and the bgl reading")

        run.tap()
        expectRowCount(5, "RecordRow.reading", in: app, "the run lists its three readings")
        run.tap()
        expectRowCount(2, "RecordRow.reading", in: app, "the run is collapsed again")
    }

    // MARK: Empty (9.7)

    @MainActor
    func testNoRecordsShowsTheEmptyState() {
        let app = launch("[]")
        XCTAssertTrue(app.staticTexts["No records"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testNoRecordMatchingTheFilterShowsTheEmptyState() {
        let app = launch(#"[{"type": "cgm", "ago": 5, "value": 6.0, "mark": "libre"}]"#)
        XCTAssertTrue(row(holding: "6.0 mmol/L · cgm", in: app).waitForExistence(timeout: 5))
        toggleFilter("cgm", in: app)
        XCTAssertTrue(app.staticTexts["No records"].waitForExistence(timeout: 5))
    }

    // MARK: Taps (9.6, 8.1, 8.5)

    @MainActor
    func testAMealRowPushesMealDetail() {
        let app = launch(everyTypeJSON)
        row(holding: "47 g carbs", in: app).tap()
        XCTAssertTrue(app.descendants(matching: .any)["MealDetailPage"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.recordsPage.waitForExistence(timeout: 5))
    }

    /// Each editable row opens its own form with no mode menu, preset list or preset action, and
    /// closing it changes nothing.
    @MainActor
    func testAnEditableRowOpensItsEditorAndClosingItChangesNothing() {
        let app = launch(everyTypeJSON)
        for (line, mode) in [("30 g · manual", "carbohydrate"), ("12 U · Bolus", "insulin"), ("6.2 mmol/L · bgl", "glucose"), ("Walk 45 min", "activity")] {
            let row = row(holding: line, in: app)
            XCTAssertTrue(row.waitForExistence(timeout: 5), line)
            let label = row.label
            row.tap()
            XCTAssertTrue(app.entryPage(mode).waitForExistence(timeout: 5), "\(line) opens the \(mode) form")
            XCTAssertFalse(app.buttons["EntryModeMenu"].exists, "no mode menu")
            XCTAssertFalse(app.buttons["EntrySaveAndAddPreset"].exists, "no preset action")
            XCTAssertFalse(app.buttons["EnterAmount"].exists, "no preset list")

            app.buttons["EntryClose"].tap()
            XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
            XCTAssertEqual(self.row(holding: line, in: app).label, label, "closing the editor changed nothing")
        }
    }

    @MainActor
    func testARowThatIsNotEditableOpensNothing() {
        let app = launch(everyTypeJSON)
        row(holding: "7.0 mmol/L · cgm", in: app).tap()
        XCTAssertFalse(app.entryPage.waitForExistence(timeout: 2))
        XCTAssertFalse(app.descendants(matching: .any)["MealDetailPage"].exists)
    }

    // MARK: Scroll position (9.5)

    /// With the list scrolled, a reading saved from the entry sheet lists above every row, and the
    /// topmost visible row stays where it was.
    @MainActor
    func testTheTopRowKeepsItsPlaceWhenARecordArrivesAbove() throws {
        let intakes = (1 ... 60).map { #"{"type": "intake", "ago": \#($0 * 10), "value": \#($0), "mark": "manual"}"# }
        let app = launch("[" + intakes.joined(separator: ", ") + "]")
        XCTAssertTrue(rows(in: app).firstMatch.waitForExistence(timeout: 5))
        let list = app.collectionViews["RecordsPage"]
        list.swipeUp()
        list.swipeUp()
        sleep(2)

        let top = app.navigationBars.firstMatch.frame.maxY
        let visible = rowsInOrder(in: app).first { $0.frame.minY >= top }
        let topRow = try XCTUnwrap(visible)
        let identifier = topRow.identifier
        let before = topRow.frame

        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://entry/glucose")))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.keys["6"].tap()
        app.keys["2"].tap()
        app.buttons["Save 6.2 mmol/L"].tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        sleep(2)

        let after = app.descendants(matching: .any)[identifier].frame
        XCTAssertEqual(after.minY, before.minY, accuracy: 1, "\(identifier) moved from \(before) to \(after)")
        list.swipeDown()
        list.swipeDown()
        list.swipeDown()
        XCTAssertTrue(row(holding: "6.2 mmol/L · bgl", in: app).waitForExistence(timeout: 5), "the reading is listed at the top")
    }
}
