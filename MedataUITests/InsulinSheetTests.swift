import SQLite3
import XCTest

/// The insulin sheet with dosing behind it (dosing section 8, 6.1, 7.12, 9.1, 11.6, 11.10). Each
/// test has a data directory of its own, every ratio at 10.0 g/U, and the app's clock held at
/// 17:30 on 25 August 2026, so its times of day and scheduled doses do not depend on when it runs.
final class InsulinSheetTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    private static let ratios = #""ratios":{"overnight":100,"breakfast":100,"lunch":100,"dinner":100}"#
    /// A target of 6.0 and every sensitivity at 2.0, so a reading has a correction.
    private static let correcting = #""target":60,"sensitivities":{"overnight":20,"breakfast":20,"lunch":20,"dinner":20}"#

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    // MARK: Opening by itself (8.6)

    @MainActor
    func testItOpensAfterTheAmountFormsSaveAndOneTapStoresItsValue() throws {
        let app = launch()
        try saveAnIntake(of: "60", in: app)

        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 5), "the insulin sheet opens by itself")
        XCTAssertTrue(source(in: app).wait(for: \.label, toEqual: "from 60 g at 10 g/U", timeout: 5))
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 6 U bolus")
        XCTAssertFalse(app.buttons["DosePill"].exists, "the carbohydrate source applies, so no correction pill")

        // Dismissing it writes nothing, and the same source is there when it is opened again.
        app.close(.entry("insulin"))
        XCTAssertEqual(try count("event WHERE type = 'insulin'"), 0)
        try open("insulin", in: app)
        XCTAssertTrue(source(in: app).wait(for: \.label, toEqual: "from 60 g at 10 g/U", timeout: 5))

        app.buttons["EntrySave"].tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try count("event WHERE type = 'insulin' AND kind = 'bolus' AND value = 6"), 1)
        XCTAssertEqual(try count("dose_snapshot WHERE suggested_units = 6"), 1, "the calculation is kept with the dose")

        // A bolus is now timed after the intake, so its source no longer applies.
        try open("insulin", in: app)
        XCTAssertTrue(source(in: app).wait(for: \.label, toEqual: "last bolus", timeout: 5))
    }

    @MainActor
    func testItOpensAfterAPresetTap() throws {
        let app = launch()
        try open("carbohydrate", in: app)
        app.buttons["Preset.Chips"].tap()

        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 5))
        XCTAssertTrue(source(in: app).wait(for: \.label, toEqual: "from 40 g at 10 g/U", timeout: 5))
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 4 U bolus")
    }

    @MainActor
    func testItDoesNotOpenBelow1UnitOrAfterABackdatedEntry() throws {
        let app = launch()
        // 4 g is 0.4 U, which rounds to none.
        try saveAnIntake(of: "4", in: app)
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.entryPage("insulin").waitForExistence(timeout: 3), "no dose to offer")

        // The day before is more than 45 minutes ago.
        try open("carbohydrate", in: app)
        app.buttons["EnterAmount"].tap()
        XCTAssertTrue(app.keyboards.keys["6"].waitForExistence(timeout: 5))
        app.keyboards.keys["6"].tap()
        app.keyboards.keys["0"].tap()
        app.datePickers["EntryTime"].buttons.firstMatch.tap()
        let day = app.buttons.matching(NSPredicate(format: "label CONTAINS '24' AND label CONTAINS 'August'")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        day.tap()
        // Closes the calendar.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(day.waitForNonExistence(timeout: 5))
        app.buttons["EntrySave"].tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.entryPage("insulin").waitForExistence(timeout: 3), "an entry for earlier opens nothing")
        XCTAssertEqual(try count("event WHERE type = 'intake'"), 2)
    }

    @MainActor
    func testItDoesNotOpenAfterAnEditOfAStoredIntake() throws {
        let app = launch()
        try saveAnIntake(of: "60", in: app)
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 5))
        app.close(.entry("insulin"))

        app.tabBars.buttons["Records"].tap()
        let row = app.descendants(matching: .any).matching(identifier: "RecordRow.intake").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.entryPage("carbohydrate").waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.keys["7"].waitForExistence(timeout: 5))
        app.keyboards.keys["7"].tap()
        app.keyboards.keys["0"].tap()
        app.buttons["EntrySave"].tap()

        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try count("event WHERE type = 'intake' AND value = 70"), 1)
        XCTAssertFalse(app.entryPage("insulin").waitForExistence(timeout: 3), "an edit opens nothing")
    }

    // MARK: The source of the opening value (8.2, 8.4, 8.5)

    @MainActor
    func testWithNothingStoredItOpensOn5Units() throws {
        let app = launch()
        try open("insulin", in: app)
        XCTAssertTrue(source(in: app).wait(for: \.label, toEqual: "U", timeout: 5))
        XCTAssertEqual(app.textFields["EntryField.units"].value as? String, "5")
        XCTAssertFalse(app.buttons["DosePill"].exists, "no target, no correction")

        app.buttons["EntrySave"].tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try count("event WHERE type = 'insulin' AND kind = 'bolus' AND value = 5"), 1)
        XCTAssertEqual(try count("dose_snapshot"), 0)
    }

    @MainActor
    func testTheLastDoseOfTheKindAndASwitchOfKindBeforeAndAfterTheValueIsChanged() throws {
        let app = launch(seed: "doses")
        try open("insulin", in: app)
        let save = app.buttons["EntrySave"]
        XCTAssertTrue(source(in: app).wait(for: \.label, toEqual: "last bolus", timeout: 5))
        XCTAssertEqual(save.label, "Save 7 U bolus")

        // Before the value is changed, a switch chooses value and source again.
        app.segmentedControls["EntryInsulinKind"].buttons["Basal"].tap()
        XCTAssertTrue(source(in: app).wait(for: \.label, toEqual: "last basal", timeout: 5))
        XCTAssertEqual(save.label, "Save 14 U basal")
        app.segmentedControls["EntryInsulinKind"].buttons["Bolus"].tap()
        XCTAssertTrue(source(in: app).wait(for: \.label, toEqual: "last bolus", timeout: 5))

        // After it, the line reads `U` and a switch keeps the value.
        app.textFields["EntryField.units"].tap()
        app.keyboards.keys["9"].tap()
        XCTAssertTrue(source(in: app).wait(for: \.label, toEqual: "U", timeout: 5))
        app.segmentedControls["EntryInsulinKind"].buttons["Basal"].tap()
        XCTAssertTrue(save.wait(for: \.label, toEqual: "Save 9 U basal", timeout: 5))
        XCTAssertEqual(source(in: app).label, "U")
    }

    @MainActor
    func testACorrectionOpensOnItsDoseNamesTheReadingAndShowsThePill() throws {
        let app = launch(seed: "high", settings: Self.correcting)
        try open("insulin", in: app)
        XCTAssertTrue(source(in: app).wait(for: \.label, toEqual: "correction from 12.4", timeout: 5))
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 3 U bolus")
        let pill = app.buttons["DosePill"]
        XCTAssertTrue(pill.waitForExistence(timeout: 5))
        XCTAssertEqual(pill.label, "3 U")

        // The pill is a new bolus's only.
        app.segmentedControls["EntryInsulinKind"].buttons["Basal"].tap()
        XCTAssertTrue(pill.waitForNonExistence(timeout: 5))
        XCTAssertEqual(source(in: app).label, "U")
    }

    @MainActor
    func testTheCorrectionPillShowsAt0UnitsAndIsGoneWithNoTarget() throws {
        var app = launch(seed: "level", settings: Self.correcting)
        try open("insulin", in: app)
        XCTAssertTrue(source(in: app).wait(for: \.label, toEqual: "U", timeout: 5))
        let pill = app.buttons["DosePill"]
        XCTAssertTrue(pill.waitForExistence(timeout: 5))
        XCTAssertEqual(pill.label, "0 U")
        pill.tap()
        let page = app.collectionViews["DoseWorkingPage"]
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertEqual(page.staticTexts["DoseWorking.result"].label, "0.1 → 0 U")
        app.terminate()

        app = launch(seed: "level")
        try open("insulin", in: app)
        XCTAssertTrue(source(in: app).wait(for: \.label, toEqual: "U", timeout: 5))
        XCTAssertFalse(app.buttons["DosePill"].waitForExistence(timeout: 2), "no target, no pill")
    }

    @MainActor
    func testAStoredDoseOpenedForEditingNamesNoSourceAndShowsNoPill() throws {
        let app = launch(seed: "doses", settings: Self.correcting)
        app.tabBars.buttons["Records"].tap()
        let row = app.descendants(matching: .any).matching(identifier: "RecordRow.insulin").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()

        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["EntrySave"].wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertFalse(source(in: app).waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["DosePill"].exists)
    }

    @MainActor
    func testOpenedByAdjustItHoldsTheSchedulesKindAndUnitsAndTheSaveLogsIt() throws {
        // 07:30 basal, on since the day before, so this morning's occurrence is outstanding.
        let app = launch(schedules: [(7 * 60 + 30, at(24, 12))], adjust: true)
        try open("insulin", in: app)
        XCTAssertTrue(source(in: app).wait(for: \.label, toEqual: "scheduled basal", timeout: 5))
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 15 U basal")
        XCTAssertTrue(app.segmentedControls["EntryInsulinKind"].buttons["Basal"].isSelected)

        app.buttons["EntrySave"].tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try count("event WHERE type = 'insulin' AND kind = 'basal' AND value = 15"), 1)
        XCTAssertEqual(try count("insulin_schedule_link"), 1)
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    // MARK: A `no bolus recorded` line (7.12)

    @MainActor
    func testFromANoBolusLineItOpensOnThatIntakesTimeAndDoseAndSavesAtTheTimeShown() throws {
        let app = launch(seed: "missed", settings: Self.correcting)
        try open("insulin", in: app)
        XCTAssertTrue(source(in: app).wait(for: \.label, toEqual: "correction from 6.2", timeout: 5))
        let pill = app.buttons["DosePill"]
        XCTAssertTrue(pill.waitForExistence(timeout: 5))
        pill.tap()
        let page = app.collectionViews["DoseWorkingPage"]
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        let line = page.buttons["DoseWorking.unbolused"]
        XCTAssertEqual(line.label, "no bolus recorded for 30 g at 16:30")
        line.tap()

        // The insulin form is already showing; it takes the line's subject where it is.
        XCTAssertTrue(page.waitForNonExistence(timeout: 5))
        XCTAssertTrue(source(in: app).wait(for: \.label, toEqual: "for 30 g at 16:30", timeout: 5))
        let save = app.buttons["EntrySave"]
        XCTAssertEqual(save.label, "Save 3 U bolus")
        let time = app.datePickers["EntryTime"]
        XCTAssertTrue(time.buttons.matching(NSPredicate(format: "label CONTAINS '16:30' OR label CONTAINS '4:30'")).firstMatch.exists, "the intake's time")

        // The value can be changed; the save stores it at the time shown, with the calculation.
        app.textFields["EntryField.units"].tap()
        app.keyboards.keys["4"].tap()
        XCTAssertTrue(save.wait(for: \.label, toEqual: "Save 4 U bolus", timeout: 5))
        save.tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try count("event AS dose JOIN event AS intake ON intake.type = 'intake' AND intake.time = dose.time WHERE dose.type = 'insulin' AND dose.value = 4"), 1)
        XCTAssertEqual(try count("dose_snapshot"), 1)
    }

    // MARK: The schedule question (11.10)

    @MainActor
    func testADoseTwoHoursBeforeAScheduleOfItsKindIsAskedAboutAndYesLogsIt() throws {
        // 19:30 basal, switched on this morning, so nothing is outstanding and it is next due in two hours.
        let app = launch(schedules: [(19 * 60 + 30, at(25, 8))])
        let alert = app.alerts["Is this your 19:30 basal?"]

        try saveABasalDose(in: app)
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["No"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try count("event WHERE type = 'insulin'"), 1)
        XCTAssertEqual(try count("insulin_schedule_link"), 0, "`No` changes nothing")

        try saveABasalDose(in: app)
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Yes"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try count("insulin_schedule_link"), 1, "`Yes` logs the occurrence")

        // The occurrence is logged, so a third dose has nothing to ask about.
        try saveABasalDose(in: app)
        XCTAssertFalse(alert.waitForExistence(timeout: 3))
        XCTAssertEqual(try count("event WHERE type = 'insulin'"), 3)
    }

    // MARK: Helpers

    /// A local time on a day of August 2026.
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 8, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    /// A first launch at 17:30 on 25 August 2026. Each schedule is a basal dose of 15 U at a
    /// minute of the day, on since an instant.
    @MainActor
    private func launch(
        seed: String? = nil, settings: String? = nil, schedules: [(minute: Int, since: Date)] = [], adjust: Bool = false
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_SEED"] = seed
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launchEnvironment["MEDATA_NOW"] = String(at(25, 17, 30).timeIntervalSince1970)
        app.launchEnvironment["MEDATA_INSULIN_SETTINGS"] = "{\(([Self.ratios] + (settings.map { [$0] } ?? [])).joined(separator: ","))}"
        let doses = schedules.map { schedule in
            #"{"id":"\#(UUID().uuidString)","minuteOfDay":\#(schedule.minute),"units":15,"kind":"basal","isOn":true,"effectiveFrom":\#(Int(schedule.since.timeIntervalSince1970 * 1000))}"#
        }
        app.launchEnvironment["MEDATA_SCHEDULES"] = "[\(doses.joined(separator: ","))]"
        app.launchEnvironment["MEDATA_ADJUST"] = adjust ? "1" : nil
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func open(_ mode: String, in app: XCUIApplication) throws {
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://entry/\(mode)")))
        XCTAssertTrue(app.entryPage.waitForExistence(timeout: 5), mode)
    }

    /// Types an amount on the carbohydrate amount form and saves it.
    @MainActor
    private func saveAnIntake(of digits: String, in app: XCUIApplication) throws {
        try open("carbohydrate", in: app)
        app.buttons["EnterAmount"].tap()
        XCTAssertTrue(app.entryPage("carbohydrate").waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.keys["6"].waitForExistence(timeout: 5))
        for digit in digits {
            app.keyboards.keys[String(digit)].tap()
        }
        app.buttons["EntrySave"].tap()
    }

    /// Saves the basal dose the insulin sheet opens on.
    @MainActor
    private func saveABasalDose(in app: XCUIApplication) throws {
        try open("insulin", in: app)
        XCTAssertTrue(source(in: app).waitForExistence(timeout: 5))
        app.segmentedControls["EntryInsulinKind"].buttons["Basal"].tap()
        let save = app.buttons["EntrySave"]
        XCTAssertTrue(save.wait(for: \.label, toEqual: "Save 5 U basal", timeout: 5))
        save.tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
    }

    /// The line beneath the value that names its source.
    @MainActor
    private func source(in app: XCUIApplication) -> XCUIElement {
        app.staticTexts["EntrySource"]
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
