import XCTest

/// The insulin sheet: what a new dose opens with and where that came from, the correction's pill,
/// opening by itself after food, and the question a dose taken early leaves (dosing 6.1, 7.12,
/// 8.1–8.6, 11.6, 11.10). Each test has a data directory of its own, the clock starts at 17:30 on
/// 25 August 2026, and every ratio is 10.0 g/U.
///
/// `MEDATA_SEED=insulin` writes a bolus of 7 U eight hours before, a basal dose of 20 U 22 hours
/// before and a reading of 12.4 five minutes before; `dose` writes 20 g at 13:30 and 60 g at 15:30.
final class InsulinSheetTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    private static let ratios = #""ratios":{"overnight":100,"breakfast":100,"lunch":100,"dinner":100}"#
    /// 2.0 mmol/L per U with a target of 6.0: the reading of 12.4 is 3.2 U too high.
    private static let correcting = "{\(ratios),\(sensitivity(20)),\"target\":60}"
    /// 20.0 mmol/L per U with a target of 10.0: it is 0.1 U too high.
    private static let correctingNothing = "{\(ratios),\(sensitivity(200)),\"target\":100}"

    private static func sensitivity(_ tenths: Int) -> String {
        #""sensitivities":{"overnight":\#(tenths),"breakfast":\#(tenths),"lunch":\#(tenths),"dinner":\#(tenths)}"#
    }

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    // MARK: Opening by itself (8.6)

    @MainActor
    func testASavedIntakeOpensTheSheetOnItsDoseAndOneTapSavesIt() throws {
        let app = launch()
        try saveIntake("62", in: app)

        expectOpening("from 62 g at 10 g/U", saving: "Save 6 U bolus", in: app)
        XCTAssertEqual(app.textFields["EntryField.units"].value as? String, "6")

        // Closed, it writes nothing, and it opens the same way again (8.6).
        let database = try AppDatabase(directory: directory)
        let before = try database.changes()
        app.close(.entry("insulin"))
        XCTAssertEqual(try database.changes(), before)
        XCTAssertEqual(try database.rows(in: "event"), 1, "the intake alone")
        try openEntry("insulin", in: app)
        expectOpening("from 62 g at 10 g/U", saving: "Save 6 U bolus", in: app)

        app.buttons["EntrySave"].tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try database.rows(in: "event"), 2)
        XCTAssertEqual(try database.rows(in: "dose_snapshot"), 1)

        // The intake has its bolus, so the next dose is not for it (8.3).
        try openEntry("insulin", in: app)
        expectOpening("last bolus", saving: "Save 6 U bolus", in: app)
    }

    @MainActor
    func testAPresetTapOpensTheSheetOnItsDose() throws {
        let app = launch()
        try openEntry("carbohydrate", in: app)
        app.buttons["Preset.Chips"].tap()
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 10))
        expectOpening("from 40 g at 10 g/U", saving: "Save 4 U bolus", in: app)
    }

    @MainActor
    func testAnIntakeOfNoDoseAndAnEditOpenNothing() throws {
        let app = launch()
        try saveIntake("4", in: app)
        expectNoSheet(in: app)

        try saveIntake("62", in: app)
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 10))
        app.close(.entry("insulin"))
        try openRecord("intake", "62 g", in: app)
        XCTAssertTrue(app.keyboards.keys["7"].waitForExistence(timeout: 5))
        type("72", in: app)
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 72 g")
        app.buttons["EntrySave"].tap()
        expectNoSheet(in: app)
    }

    /// Eaten at 15:30 and entered at 17:30: too long ago for the sheet to open by itself.
    @MainActor
    func testABackdatedIntakeOpensNothing() throws {
        let app = launch()
        try openEntry("carbohydrate", in: app)
        app.buttons["EnterAmount"].tap()
        XCTAssertTrue(app.keyboards.keys["1"].waitForExistence(timeout: 5))
        type("62", in: app)
        let time = app.datePickers["EntryTime"].buttons.matching(NSPredicate(format: "label CONTAINS '17:3'")).firstMatch
        XCTAssertTrue(time.waitForExistence(timeout: 5))
        time.tap()
        let hour = app.pickerWheels.firstMatch
        XCTAssertTrue(hour.waitForExistence(timeout: 5))
        hour.adjust(toPickerWheelValue: "15")
        // The bar's title is the mode menu, so the wheel is closed from the bar's empty end.
        app.navigationBars.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(hour.waitForNonExistence(timeout: 5))
        app.buttons["EntrySave"].tap()
        expectNoSheet(in: app)

        app.tabBars.buttons["Records"].tap()
        XCTAssertTrue(record("intake", "62 g, manual, 25 Aug 2026, 15:3", in: app).waitForExistence(timeout: 10))
    }

    // MARK: The other sources (8.1, 8.2, 8.4, 8.5)

    @MainActor
    func testWithNothingRecordedTheSheetOpensOnFiveUnits() throws {
        let app = launch()
        try openEntry("insulin", in: app)
        expectOpening("U", saving: "Save 5 U bolus", in: app)
        XCTAssertFalse(app.buttons["DosePill"].exists, "nothing to correct from")
    }

    @MainActor
    func testASwitchOfKindOpensOnThatKindsLastDoseUntilTheValueIsChanged() throws {
        let app = launch(seed: "insulin")
        try openEntry("insulin", in: app)
        expectOpening("last bolus", saving: "Save 7 U bolus", in: app)
        XCTAssertFalse(app.buttons["DosePill"].exists, "no target is set")

        app.buttons["Basal"].tap()
        expectOpening("last basal", saving: "Save 20 U basal", in: app)
        app.buttons["Bolus"].tap()
        expectOpening("last bolus", saving: "Save 7 U bolus", in: app)

        type("8", in: app)
        expectOpening("U", saving: "Save 8 U bolus", in: app)
        app.buttons["Basal"].tap()
        expectOpening("U", saving: "Save 8 U basal", in: app)
    }

    @MainActor
    func testAStoredDoseNamesNoSourceAndShowsNoPill() throws {
        let app = launch(seed: "insulin", settings: Self.correcting)
        try openRecord("insulin", "7 U", in: app)
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["EntryField.units"].value as? String, "7")
        XCTAssertFalse(app.buttons["DosePill"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.staticTexts["EntrySource"].exists)
        app.buttons["Basal"].tap()
        XCTAssertTrue(app.buttons["EntrySave"].wait(for: \.label, toEqual: "Save 7 U basal", timeout: 5))
    }

    /// `Adjust` on a dose due at 17:00 (11.6). Its save logs it.
    @MainActor
    func testAdjustOpensOnTheScheduledDoseAndItsSaveLogsIt() throws {
        let app = launch(schedule: (17 * 60, 13), adjusts: true)
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 10))
        expectOpening("scheduled basal", saving: "Save 13 U basal", in: app)
        type("12", in: app)
        app.buttons["EntrySave"].tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2), "it is known which dose this was")
        XCTAssertEqual(try AppDatabase(directory: directory).rows(in: "insulin_schedule_link"), 1)
    }

    /// The line names the earlier of two meals with no bolus. The dose is for that one, at its time.
    @MainActor
    func testADoseFromANoBolusLineIsStoredAtItsMealsTime() throws {
        let app = launch(seed: "dose")
        try openEntry("carbohydrate", in: app)
        app.buttons["EnterAmount"].tap()
        XCTAssertTrue(app.keyboards.keys["1"].waitForExistence(timeout: 5))
        type("10", in: app)
        XCTAssertTrue(app.buttons["DosePill"].waitForExistence(timeout: 5))
        tapNoBolusLine("20 g at 13:30", in: app)
        app.buttons["EntrySave"].tap()

        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 10))
        expectOpening("for 20 g at 13:30", saving: "Save 2 U bolus", in: app)
        app.buttons["EntrySave"].tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        app.tabBars.buttons["Records"].tap()
        XCTAssertTrue(record("insulin", "2 U, Bolus, 25 Aug 2026, 13:30", in: app).waitForExistence(timeout: 10))
    }

    /// From the working of the insulin form's own pill, the form is filled again for the meal; with
    /// units typed it is kept, and the insulin mode opens for the meal once it closes (platform 6.10).
    @MainActor
    func testANoBolusLineOverTheInsulinFormFillsItAgainOrWaitsForIt() throws {
        let app = launch(seed: "dose", settings: Self.correcting)
        try openEntry("glucose", in: app)
        XCTAssertTrue(app.keyboards.keys["1"].waitForExistence(timeout: 5))
        type("124", in: app)
        app.buttons["EntrySave"].tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        try openEntry("insulin", in: app)
        XCTAssertTrue(app.buttons["DosePill"].waitForExistence(timeout: 5))

        tapNoBolusLine("60 g at 15:30", in: app)
        expectOpening("for 60 g at 15:30", saving: "Save 7 U bolus", in: app)
        app.close(.entry("insulin"))

        try openEntry("insulin", in: app)
        // 3.2 for the reading, and 2.7 and 0.1 for what the two meals still need.
        expectOpening("correction from 12.4", saving: "Save 6 U bolus", in: app)
        type("9", in: app)
        tapNoBolusLine("20 g at 13:30", in: app)
        expectOpening("U", saving: "Save 9 U bolus", in: app)
        app.buttons["EntryClose"].tap()
        expectOpening("for 20 g at 13:30", saving: "Save 2 U bolus", in: app)

        // It was for that opening alone.
        app.close(.entry("insulin"))
        try openEntry("insulin", in: app)
        expectOpening("correction from 12.4", saving: "Save 6 U bolus", in: app)
    }

    // MARK: The correction (6.1)

    @MainActor
    func testTheCorrectionHasItsPillAndWorkingUntilFoodIsTheSource() throws {
        let app = launch(seed: "insulin", settings: Self.correcting)
        try openEntry("insulin", in: app)
        expectOpening("correction from 12.4", saving: "Save 3 U bolus", in: app)
        let pill = app.buttons["DosePill"]
        XCTAssertTrue(pill.waitForExistence(timeout: 5))
        XCTAssertEqual(pill.label, "3 U")
        attachScreenshot(of: app, named: "Correction")

        pill.tap()
        let page = app.collectionViews["DoseWorkingPage"]
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertTrue(page.descendants(matching: .any)["WorkingLine.correction"].waitForExistence(timeout: 5))
        XCTAssertFalse(page.descendants(matching: .any)["WorkingLine.coverage"].exists)
        app.buttons["DoseWorkingClose"].tap()
        XCTAssertTrue(page.waitForNonExistence(timeout: 5))

        app.buttons["Basal"].tap()
        XCTAssertTrue(pill.waitForNonExistence(timeout: 5))
        app.buttons["Bolus"].tap()
        XCTAssertTrue(pill.waitForExistence(timeout: 5))
        app.close(.entry("insulin"))

        try saveIntake("62", in: app)
        // 6.2 for the food and 3.2 for the reading.
        expectOpening("from 62 g at 10 g/U", saving: "Save 9 U bolus", in: app)
        XCTAssertFalse(pill.waitForExistence(timeout: 2))
    }

    @MainActor
    func testACorrectionOfNoneIsShownAndIsNoSource() throws {
        let app = launch(seed: "insulin", settings: Self.correctingNothing)
        try openEntry("insulin", in: app)
        expectOpening("last bolus", saving: "Save 7 U bolus", in: app)
        XCTAssertTrue(app.buttons["DosePill"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["DosePill"].label, "0 U")
    }

    // MARK: The question (11.10)

    @MainActor
    func testADoseTakenEarlyAsksWhetherItWasTheScheduledOne() throws {
        let app = launch(schedule: (19 * 60 + 30, 15))
        let database = try AppDatabase(directory: directory)
        for (answer, links) in [("No", Int64(0)), ("Yes", 1)] {
            try openEntry("insulin", in: app)
            app.buttons["Basal"].tap()
            app.buttons["EntrySave"].tap()
            let alert = app.alerts["Is this your 19:30 basal?"]
            XCTAssertTrue(alert.waitForExistence(timeout: 10), answer)
            XCTAssertEqual(alert.buttons.allElementsBoundByIndex.map(\.label).sorted(), ["No", "Yes"])
            XCTAssertFalse(app.entryPage.exists, "it waits for the sheet to close")
            alert.buttons[answer].tap()
            XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
            XCTAssertEqual(try database.rows(in: "insulin_schedule_link"), links, answer)
        }

        // It is logged, so the next one is not asked about.
        try openEntry("insulin", in: app)
        app.buttons["Basal"].tap()
        app.buttons["EntrySave"].tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2))
        XCTAssertEqual(try database.rows(in: "event"), 3)
    }

    // MARK: Helpers

    /// `schedule` is a basal dose switched on at midday: its local minute of the day and its units.
    @MainActor
    private func launch(
        seed: String? = nil, settings: String = "{\(ratios)}", schedule: (minute: Int, units: Int)? = nil, adjusts: Bool = false
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launchEnvironment["MEDATA_NOW"] = "2026-08-25T17:30"
        app.launchEnvironment["MEDATA_SEED"] = seed
        app.launchEnvironment["MEDATA_INSULIN_SETTINGS"] = settings
        // Without the date, yesterday's would be outstanding.
        let midday = Calendar.current.date(from: DateComponents(year: 2026, month: 8, day: 25, hour: 12)) ?? .distantPast
        app.launchEnvironment["MEDATA_SCHEDULES"] = schedule.map {
            #"[{"id":"\#(UUID().uuidString)","minuteOfDay":\#($0.minute),"units":\#($0.units),"kind":"basal","isOn":true,"effectiveFrom":\#(Int(midday.timeIntervalSince1970) * 1000)}]"#
        }
        app.launchEnvironment["MEDATA_ADJUST"] = adjusts ? "1" : nil
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func openEntry(_ mode: String, in app: XCUIApplication) throws {
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://entry/\(mode)")))
        XCTAssertTrue(app.entryPage(mode == "carbohydrate" ? "intake" : mode).waitForExistence(timeout: 10), mode)
        if mode == "insulin" {
            XCTAssertTrue(app.keyboards.keys["1"].waitForExistence(timeout: 5))
        }
    }

    @MainActor
    private func saveIntake(_ grams: String, in app: XCUIApplication) throws {
        try openEntry("carbohydrate", in: app)
        app.buttons["EnterAmount"].tap()
        XCTAssertTrue(app.keyboards.keys["1"].waitForExistence(timeout: 5))
        type(grams, in: app)
        app.buttons["EntrySave"].tap()
    }

    @MainActor
    private func type(_ digits: String, in app: XCUIApplication) {
        for digit in digits {
            app.keyboards.keys[String(digit)].tap()
        }
    }

    /// Opens the pill's working and taps the line of one meal, which closes the working.
    @MainActor
    private func tapNoBolusLine(_ meal: String, in app: XCUIApplication) {
        app.buttons["DosePill"].tap()
        let page = app.collectionViews["DoseWorkingPage"]
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        page.swipeUp()      // to full height, where every line is drawn
        let line = page.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "no bolus recorded for \(meal)")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 5), meal)
        line.tap()
        XCTAssertTrue(page.waitForNonExistence(timeout: 5))
    }

    /// The line beneath the value, and the save control, which names the value and the kind.
    @MainActor
    private func expectOpening(_ source: String, saving label: String, in app: XCUIApplication) {
        let line = app.staticTexts["EntrySource"]
        XCTAssertTrue(line.waitForExistence(timeout: 5), source)
        XCTAssertTrue(line.wait(for: \.label, toEqual: source, timeout: 5), "\(line.label), not \(source)")
        let save = app.buttons["EntrySave"]
        XCTAssertTrue(save.wait(for: \.label, toEqual: label, timeout: 5), "\(save.label), not \(label)")
        XCTAssertTrue(save.isEnabled)
    }

    /// The sheet closes and no other takes its place.
    @MainActor
    private func expectNoSheet(in app: XCUIApplication) {
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.entryPage.waitForExistence(timeout: 3))
    }

    @MainActor
    private func record(_ kind: String, _ start: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", "RecordRow.\(kind)", start)).firstMatch
    }

    @MainActor
    private func openRecord(_ kind: String, _ start: String, in app: XCUIApplication) throws {
        app.tabBars.buttons["Records"].tap()
        XCTAssertTrue(record(kind, start, in: app).waitForExistence(timeout: 10))
        record(kind, start, in: app).tap()
        XCTAssertTrue(app.entryPage.waitForExistence(timeout: 10))
    }

    @MainActor
    private func attachScreenshot(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
