import XCTest

/// The Records page (records 9.1–9.7, 8.1, 8.5, 10.1–10.6, 10.11). A Debug build given
/// `MEDATA_RECORDS` starts from an empty database of its own holding the records that JSON names,
/// `ago` minutes before launch, so a test can show readings and meals that cannot be typed by hand.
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
    /// settings. `MEDATA_REFUSE_DELETE` in `environment` makes every deletion fail.
    @MainActor
    private func launch(_ records: String, reset: Bool = true, environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_RECORDS"] = records
        if reset {
            app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        }
        app.launchEnvironment.merge(environment) { $1 }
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

    /// Switches one item of the filter menu.
    @MainActor
    private func toggleFilter(_ item: String, in app: XCUIApplication) {
        choose(item, from: "RecordsFilter", in: app)
    }

    /// Opens the menu and taps its item once the menu has stopped opening: a tap during its
    /// animation can land on another item.
    @MainActor
    private func choose(_ item: String, from menu: String, in app: XCUIApplication) {
        app.buttons[menu].tap()
        let menuItem = app.buttons[item]
        XCTAssertTrue(menuItem.waitForExistence(timeout: 5), "\(menu) lists \(item)")
        settle(menuItem)
        menuItem.tap()
    }

    /// Waits until the element's frame stops changing.
    @MainActor
    private func settle(_ element: XCUIElement) {
        var frame = element.frame
        for _ in 0 ..< 20 {
            usleep(100_000)
            if element.frame == frame { break }
            frame = element.frame
        }
    }

    /// Taps the confirming action of a deletion's confirmation, once it has settled.
    @MainActor
    private func confirm(_ action: String, in app: XCUIApplication) {
        // The tree holds each action of a confirmation twice.
        let button = app.buttons[action].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the confirmation offers \(action)")
        settle(button)
        button.tap()
    }

    // MARK: Rows (9.1, 9.3)

    @MainActor
    func testEachTypesRowShowsItsValueLineAndItsDateAndTimeNewestFirst() {
        let app = launch(everyTypeJSON)
        let shown = rowsInOrder(in: app)
        XCTAssertEqual(shown.count, everyType.count, shown.map(\.label).description)
        for (row, expected) in zip(shown, everyType) {
            XCTAssertTrue(row.label.contains(expected.line), "\(row.label) holds \(expected.line)")
            // The `en_IE` short time does not pad the hour: `1:05`, `14:32`.
            XCTAssertNotNil(row.label.range(of: #"[0-9]{1,2} [A-Z][a-z]{2} [0-9]{4}, [0-9]{1,2}:[0-9]{2}"#, options: .regularExpression), row.label)
        }
        XCTAssertNotNil(shown.last?.label.range(of: #"[0-9]{1,2}:[0-9]{2} – [0-9]{1,2}:[0-9]{2}"#, options: .regularExpression), "the run's first and last times")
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

    // MARK: Swipe (10.1)

    /// A swipe shows `Delete` and deletes nothing; a tap on `Delete` deletes the record with no
    /// confirmation; a full swipe deletes nothing; a run has no swipe.
    @MainActor
    func testASwipeShowsDeleteAndOnlyItsTapDeletes() {
        let app = launch(everyTypeJSON)
        let intake = row(holding: "30 g · manual", in: app)
        XCTAssertTrue(intake.waitForExistence(timeout: 5))
        intake.swipeLeft()
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "the swipe shows Delete")
        XCTAssertTrue(intake.exists, "the swipe alone deletes nothing")
        delete.tap()
        XCTAssertTrue(row(holding: "30 g · manual", in: app).waitForNonExistence(timeout: 5), "the tap deletes the record")
        XCTAssertFalse(app.alerts.firstMatch.exists || app.sheets.firstMatch.exists, "with no confirmation")
        expectRowCount(everyType.count - 1, "RecordRow.", in: app, "one row fewer")

        let insulin = row(holding: "12 U · Bolus", in: app)
        insulin.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: insulin.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)))
        sleep(1)
        XCTAssertTrue(row(holding: "12 U · Bolus", in: app).exists, "a full swipe deletes nothing")
        expectRowCount(everyType.count - 1, "RecordRow.", in: app, "a full swipe deletes nothing")
        row(holding: "12 U · Bolus", in: app).swipeRight()
        XCTAssertTrue(app.buttons["Delete"].waitForNonExistence(timeout: 5), "the swipe action closes")

        // A swipe on a row with no swipe action reaches the list as a tap, which opens the run.
        rows("RecordRow.run", in: app).firstMatch.swipeLeft()
        XCTAssertFalse(app.buttons["Delete"].waitForExistence(timeout: 2), "a run has no swipe")
    }

    // MARK: Select (10.2, 10.3, 10.6)

    /// Marked rows are deleted by `Delete (n)` after a confirmation naming the number, singular for
    /// one; `Cancel` deletes nothing, and the deletion ends `Select`.
    @MainActor
    func testSelectMarksRowsAndDeleteDeletesThemAfterAConfirmation() {
        let app = launch(everyTypeJSON)
        let walk = row(holding: "Walk 45 min", in: app)
        XCTAssertTrue(walk.waitForExistence(timeout: 5))
        app.buttons["Select"].tap()
        let none = app.buttons["Delete (0)"]
        XCTAssertTrue(none.waitForExistence(timeout: 5))
        XCTAssertFalse(none.isEnabled, "nothing marked")

        walk.tap()
        XCTAssertTrue(app.buttons["Delete (1)"].waitForExistence(timeout: 5))
        XCTAssertTrue(row(holding: "Walk 45 min", in: app).isSelected, "the row shows its mark")
        app.buttons["Delete (1)"].tap()
        let one = app.buttons["Delete 1 Record"].firstMatch
        XCTAssertTrue(one.waitForExistence(timeout: 5), "the confirmation names one record")
        settle(one)
        // The confirmation is a popover with no Cancel button; a tap outside it cancels.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        XCTAssertTrue(one.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row(holding: "Walk 45 min", in: app).exists, "Cancel deletes nothing")

        row(holding: "12 U · Bolus", in: app).tap()
        app.buttons["Delete (2)"].tap()
        confirm("Delete 2 Records", in: app)
        XCTAssertTrue(row(holding: "Walk 45 min", in: app).waitForNonExistence(timeout: 5))
        XCTAssertFalse(row(holding: "12 U · Bolus", in: app).exists)
        expectRowCount(6, "RecordRow.", in: app, "the two marked rows are gone")
        XCTAssertTrue(app.buttons["Select"].waitForExistence(timeout: 5), "the deletion ends Select")
    }

    /// Marking a run marks the readings in it; `Select All` marks every record of the listed types,
    /// and switching a type off drops its marks.
    @MainActor
    func testARunMarksItsReadingsAndSelectAllMarksEveryListedRecord() {
        let app = launch(everyTypeJSON)
        let run = rows("RecordRow.run", in: app).firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 5))
        app.buttons["Select"].tap()
        run.tap()
        XCTAssertTrue(app.buttons["Delete (3)"].waitForExistence(timeout: 5), "the run's three readings")

        app.buttons["Deselect All"].tap()
        XCTAssertTrue(app.buttons["Delete (0)"].waitForExistence(timeout: 5))
        app.buttons["Select All"].tap()
        XCTAssertTrue(app.buttons["Delete (10)"].waitForExistence(timeout: 5), "every record of every listed type")

        toggleFilter("cgm", in: app)
        XCTAssertTrue(app.buttons["Delete (6)"].waitForExistence(timeout: 5), "the four cgm readings are no longer marked")
    }

    // MARK: Bulk deletes (10.4–10.6)

    /// The count covers every type from the first day's start to the last day's end and follows a
    /// change of date; the deletion follows a confirmation naming it.
    @MainActor
    func testDeleteByDateCountsTheDaysAndDeletesThem() throws {
        let records = """
            [{"type": "intake", "ago": 1, "value": 30, "mark": "manual"},
             {"type": "intake", "ago": 2880, "value": 40, "mark": "manual"},
             {"type": "cgm", "ago": 2881, "value": 6.0, "mark": "libre"}]
            """
        let app = launch(records)
        XCTAssertTrue(row(holding: "30 g · manual", in: app).waitForExistence(timeout: 5))
        toggleFilter("cgm", in: app)

        choose("Delete by Date…", from: "RecordsMore", in: app)
        let count = app.staticTexts["DeleteByDateCount"]
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        wait(for: "label ENDSWITH %@", ", 1", on: count, "today holds one record")

        try pick(daysAgo: 2, on: "DeleteByDateFrom", in: app)
        wait(for: "label ENDSWITH %@", ", 3", on: count, "the count follows the date, whatever the filter")

        app.buttons["DeleteByDateDelete"].tap()
        confirm("Delete 3 Records", in: app)
        XCTAssertTrue(app.staticTexts["No records"].waitForExistence(timeout: 5))
        toggleFilter("cgm", in: app)
        XCTAssertTrue(app.staticTexts["No records"].waitForExistence(timeout: 5), "the cgm reading is gone too")
    }

    @MainActor
    func testDeleteAllRecordsDeletesEveryTypeWhateverTheFilter() {
        let app = launch(everyTypeJSON)
        XCTAssertTrue(rows("RecordRow.run", in: app).firstMatch.waitForExistence(timeout: 5))
        toggleFilter("cgm", in: app)
        expectRowCount(0, "RecordRow.run", in: app, "cgm is off")

        choose("Delete All Records…", from: "RecordsMore", in: app)
        confirm("Delete 10 Records", in: app)
        XCTAssertTrue(app.staticTexts["No records"].waitForExistence(timeout: 5))
        toggleFilter("cgm", in: app)
        XCTAssertTrue(app.staticTexts["No records"].waitForExistence(timeout: 5), "the cgm readings are gone too")
    }

    // MARK: Failure (10.11)

    @MainActor
    func testAFailedDeletionSaysSoAndChangesNothing() {
        let app = launch(everyTypeJSON, environment: ["MEDATA_REFUSE_DELETE": "1"])
        let intake = row(holding: "30 g · manual", in: app)
        XCTAssertTrue(intake.waitForExistence(timeout: 5))
        intake.swipeLeft()
        app.buttons["Delete"].tap()

        let alert = app.alerts["Delete failed"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "Records says the delete failed")
        alert.buttons.firstMatch.tap()
        XCTAssertTrue(row(holding: "30 g · manual", in: app).exists)
        expectRowCount(everyType.count, "RecordRow.", in: app, "no record was removed")
    }

    /// Opens the compact date picker and picks the day `days` before today in its calendar.
    @MainActor
    private func pick(daysAgo days: Int, on picker: String, in app: XCUIApplication) throws {
        let calendar = Calendar.current
        let today = Date.now
        let day = try XCTUnwrap(calendar.date(byAdding: .day, value: -days, to: today))
        app.datePickers[picker].buttons.firstMatch.tap()
        if calendar.component(.month, from: day) != calendar.component(.month, from: today) {
            let previous = app.buttons["Previous Month"]
            XCTAssertTrue(previous.waitForExistence(timeout: 5))
            previous.tap()
        }
        let month = calendar.monthSymbols[calendar.component(.month, from: day) - 1]
        let number = calendar.component(.day, from: day)
        let dayButton = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@ AND label MATCHES %@", month, ".*\\b\(number)\\b.*")
        ).firstMatch
        XCTAssertTrue(dayButton.waitForExistence(timeout: 5), "the calendar shows \(month) \(number)")
        dayButton.tap()
        // The calendar stays open over the sheet's top, and a tap in the status bar does not close
        // it. A tap on the count's row, below the calendar and with no action, does.
        app.staticTexts["DeleteByDateCount"].tap()
        XCTAssertTrue(app.buttons["DatePicker.PreviousMonth"].waitForNonExistence(timeout: 5), "the calendar closes")
    }
}
