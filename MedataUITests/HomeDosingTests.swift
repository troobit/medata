import SQLite3
import XCTest

/// What dosing puts on Home: a card for each outstanding scheduled dose, and a line for a low
/// with no carbohydrate recorded (dosing 11.5, 11.6, 11.8, 15.2 to 15.6). Each test has a data
/// directory of its own and the app's clock held at 17:30 on 25 August 2026. The `lows` seed
/// holds two `cgm` readings below the range at 04:10 and 04:15 that day and a basal dose at 01:30.
final class HomeDosingTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    // MARK: The scheduled-dose card (11.8)

    @MainActor
    func testACardShowsTheDoseAboveTheLowLineAndLogWritesItAndRemovesTheCard() throws {
        let app = launch(schedule: true)
        let log = app.buttons["ScheduledDoseCard.log"]

        XCTAssertTrue(log.waitForExistence(timeout: 5))
        XCTAssertEqual(log.label, "Log 15 U basal")
        XCTAssertEqual(app.staticTexts["ScheduledDoseCard.title"].label, "15 U basal")
        XCTAssertEqual(app.staticTexts["ScheduledDoseCard.due"].label, "due 07:30")
        XCTAssertEqual(app.staticTexts["ScheduledDoseCard.last"].label, "last basal 16 h ago")
        // Between the glucose and the grid, the card first and then the line.
        let line = app.buttons["LowLine"]
        XCTAssertLessThan(app.buttons["HomeGlucose"].frame.maxY, log.frame.minY)
        XCTAssertLessThan(app.buttons["ScheduledDoseCard.settings"].frame.maxY, line.frame.minY)
        XCTAssertLessThan(line.frame.maxY, app.buttons["HomeEntry.intake"].frame.minY)
        XCTAssertFalse(app.alerts.firstMatch.exists)

        log.tap()

        XCTAssertTrue(log.waitForNonExistence(timeout: 5), "the card goes once the dose is written")
        XCTAssertEqual(try count("event WHERE type = 'insulin' AND kind = 'basal' AND value = 15 AND time = \(milliseconds(17, 30))"), 1)
        XCTAssertEqual(try count("insulin_schedule_link WHERE due = \(milliseconds(7, 30))"), 1, "the due time is kept beside the dose")
        XCTAssertTrue(line.exists, "the line is not the card's")
    }

    @MainActor
    func testAdjustOpensTheInsulinSheetOnTheScheduleAndSavingRemovesTheCard() throws {
        let app = launch(schedule: true)
        let adjust = app.buttons["ScheduledDoseCard.adjust"]
        XCTAssertTrue(adjust.waitForExistence(timeout: 5))

        adjust.tap()

        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["EntrySource"].wait(for: \.label, toEqual: "scheduled basal", timeout: 5))
        XCTAssertTrue(app.segmentedControls["EntryInsulinKind"].buttons["Basal"].isSelected)
        let save = app.buttons["EntrySave"]
        XCTAssertEqual(save.label, "Save 15 U basal")
        XCTAssertEqual(try count("insulin_schedule_link"), 0, "opening the sheet writes nothing")

        save.tap()

        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        XCTAssertTrue(adjust.waitForNonExistence(timeout: 5), "the occurrence is logged")
        XCTAssertEqual(try count("insulin_schedule_link"), 1)
    }

    @MainActor
    func testTheThirdControlShowsInsulinSettings() {
        let app = launch(schedule: true)
        let settings = app.buttons["ScheduledDoseCard.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))

        settings.tap()

        XCTAssertTrue(app.collectionViews["InsulinSettingsPage"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Settings"].isSelected)
    }

    // MARK: The low line (15.2 to 15.6)

    @MainActor
    func testTheLowLineOpensThePresetListAtTheLowsTimeAndAPresetAnswersIt() throws {
        let app = launch(schedule: false)
        let line = app.buttons["LowLine"]
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        XCTAssertEqual(line.label, "low at 04:10 · add what you had")
        XCTAssertEqual(app.buttons["LowLine.noeat"].label, "noeat")
        XCTAssertFalse(app.buttons["ScheduledDoseCard.log"].exists, "nothing is outstanding")

        line.tap()

        XCTAssertTrue(app.entryPage("intake").waitForExistence(timeout: 5))
        XCTAssertTrue(app.datePickers["EntryTime"].exists, "the list shows the time it will store at")
        app.buttons["Preset.Chips"].tap()

        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try count("event WHERE type = 'intake' AND mark = 'quick add' AND time = \(milliseconds(4, 10))"), 1)
        XCTAssertFalse(app.entryPage("insulin").waitForExistence(timeout: 3), "an intake for a low hours ago offers no bolus")
        XCTAssertTrue(line.waitForNonExistence(timeout: 5), "the low is answered")
        XCTAssertEqual(try count("low_dismissal"), 0)
    }

    @MainActor
    func testNoeatRemovesTheLineAndItStaysGoneAfterARelaunch() throws {
        var app = launch(schedule: false)
        let noeat = app.buttons["LowLine.noeat"]
        XCTAssertTrue(noeat.waitForExistence(timeout: 5))

        noeat.tap()

        XCTAssertTrue(app.buttons["LowLine"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(try count("low_dismissal WHERE time = \(milliseconds(4, 10))"), 1)
        XCTAssertEqual(try count("event WHERE type = 'intake'"), 0, "the choice is not an event")

        app.terminate()
        app = launch(schedule: false)
        XCTAssertFalse(app.buttons["LowLine"].waitForExistence(timeout: 3))
        XCTAssertEqual(try count("reading"), 2, "the readings are still stored")
    }

    // MARK: Helpers

    /// A local time on 25 August 2026.
    private func at(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 8, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    /// A time of 25 August 2026 as the database stores it.
    private func milliseconds(_ hour: Int, _ minute: Int) -> Int {
        Int(at(25, hour, minute).timeIntervalSince1970 * 1000)
    }

    /// A launch at 17:30 on 25 August 2026 with the `lows` seed. With `schedule`, a basal dose of
    /// 15 U at 07:30 has been on since noon the day before, so today's occurrence is outstanding.
    @MainActor
    private func launch(schedule: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_SEED"] = "lows"
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launchEnvironment["MEDATA_NOW"] = String(at(25, 17, 30).timeIntervalSince1970)
        app.launchEnvironment["MEDATA_NOTIFICATIONS"] = "granted"
        let since = Int(at(24, 12, 0).timeIntervalSince1970 * 1000)
        let dose = #"{"id":"\#(UUID().uuidString)","minuteOfDay":450,"units":15,"kind":"basal","isOn":true,"effectiveFrom":\#(since)}"#
        app.launchEnvironment["MEDATA_SCHEDULES"] = schedule ? "[\(dose)]" : "[]"
        app.launch()
        XCTAssertTrue(app.buttons["HomeGlucose"].waitForExistence(timeout: 10))
        return app
    }

    /// `SELECT count(*) FROM` the rest, on the app's database.
    private func count(_ from: String) throws -> Int {
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        guard sqlite3_open_v2("\(directory)/medata.sqlite", &connection, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadUnknown)
        }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(connection, "SELECT count(*) FROM \(from)", -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW else { throw CocoaError(.fileReadCorruptFile) }
        return Int(sqlite3_column_int(statement, 0))
    }
}
