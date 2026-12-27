import XCTest

/// What Home shows for dosing: the card of the scheduled dose that is due or next and the line for a low
/// with no carbohydrate recorded (dosing 11.5, 11.6, 11.8, 11.12, 15.2–15.6). Each test has a data
/// directory of its own. Unless a test says otherwise, the clock starts at 06:00 on 25 August 2026,
/// with 15 U basal due at 05:30. `MEDATA_SEED=low` writes
/// `cgm` readings below 3.9 at 02:00 and from 04:10 to 04:20 and a basal dose of 20 U sixteen and a half hours before.
final class HomeDosingTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    // MARK: The card (11.8)

    @MainActor
    func testACardShowsTheDoseThatIsDueAndLogWritesIt() throws {
        let app = launch()
        let card = app.staticTexts["ScheduledDose"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertEqual(card.label, "15 U basal · 05:30")
        XCTAssertEqual(app.staticTexts["ScheduledDoseLast"].label, "last basal 16 h ago")
        let log = app.buttons["ScheduledDoseLog"]
        XCTAssertEqual(log.label, "Log 15 U basal")
        // The glucose, the card's text, its row of `Log` and `Adjust`, the line, then the grid.
        let adjust = app.buttons["ScheduledDoseAdjust"]
        let order = [[app.buttons["HomeGlucose"]], [card], [log, adjust], [app.buttons["LowLine"]], [app.buttons["HomeEntry.intake"]]]
        for (above, below) in zip(order, order.dropFirst()) {
            for (above, below) in above.flatMap({ above in below.map { (above, $0) } }) {
                XCTAssertLessThanOrEqual(above.frame.maxY, below.frame.minY, "\(above.label) is above \(below.label)")
            }
        }
        XCTAssertLessThanOrEqual(log.frame.maxX, adjust.frame.minX)
        assertNothingWasRaised(in: app)
        attachScreenshot(of: app, named: "Home")

        let database = try AppDatabase(directory: directory)
        log.tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try database.rows(in: "event"), 2)
        XCTAssertEqual(try database.rows(in: "insulin_schedule_link"), 1)
        XCTAssertTrue(app.buttons["LowLine"].exists)
        assertNothingWasRaised(in: app)

        app.tabBars.buttons["Records"].tap()
        XCTAssertTrue(record("insulin", "15 U, Basal, 25 Aug 2026, 06:0", in: app).waitForExistence(timeout: 10), "timed when it was logged")
        app.tabBars.buttons["Home"].tap()
        XCTAssertTrue(app.buttons["LowLine"].waitForExistence(timeout: 5))
        XCTAssertFalse(card.exists)
    }

    @MainActor
    func testTheCardShowsFromTwoHoursBeforeItsDoseIsDue() {
        var app = launch(schedules: [480])
        let card = app.staticTexts["ScheduledDose"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertEqual(card.label, "15 U basal · 08:00")

        app.terminate()
        app = launch(at: "08:00", schedules: [480])
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertEqual(card.label, "15 U basal · 08:00")

        app.terminate()
        app = launch(schedules: [481])
        // The card is worked out with the line, so once that shows the card would too.
        XCTAssertTrue(app.buttons["LowLine"].waitForExistence(timeout: 5))
        XCTAssertFalse(card.exists)
    }

    @MainActor
    func testOnlyTheLatestDueShowsAndDismissingItWritesNothing() throws {
        let app = launch(schedules: [300, 330])
        let cards = app.staticTexts.matching(identifier: "ScheduledDose")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(cards.allElementsBoundByIndex.map(\.label), ["15 U basal · 05:30"])

        let dismiss = app.buttons["ScheduledDoseDismiss"]
        XCTAssertEqual(dismiss.label, "Dismiss")
        dismiss.tap()
        XCTAssertTrue(cards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertFalse(cards.firstMatch.waitForExistence(timeout: 2), "nor does the one due at 05:00")
        let database = try AppDatabase(directory: directory)
        XCTAssertEqual(try database.rows(in: "event"), 1)
        XCTAssertEqual(try database.rows(in: "insulin_schedule_link"), 0)
        assertNothingWasRaised(in: app)
    }

    /// The dose due at 07:00 takes the card of the one due at 05:30. XCTest's double tap ends before that card
    /// is up; four taps last about half a second, as a slow double tap does.
    @MainActor
    func testASecondTapOnDismissLeavesTheNextDosesCard() throws {
        let app = launch(schedules: [330, 420])
        let card = app.staticTexts["ScheduledDose"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertEqual(card.label, "15 U basal · 05:30")

        app.buttons["ScheduledDoseDismiss"].tap(withNumberOfTaps: 4, numberOfTouches: 1)
        expectCard("15 U basal · 07:00", in: app)

        // A tap after that is for the card it is on.
        enabled("ScheduledDoseDismiss", in: app).tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try AppDatabase(directory: directory).rows(in: "event"), 1)
    }

    @MainActor
    func testASecondTapOnLogWritesNoSecondDose() throws {
        let app = launch(schedules: [330, 420])
        XCTAssertTrue(app.buttons["ScheduledDoseLog"].waitForExistence(timeout: 5))
        let database = try AppDatabase(directory: directory)

        app.buttons["ScheduledDoseLog"].tap(withNumberOfTaps: 4, numberOfTouches: 1)
        expectCard("15 U basal · 07:00", in: app)
        XCTAssertEqual(try database.rows(in: "insulin_schedule_link"), 1)

        enabled("ScheduledDoseLog", in: app).tap()
        XCTAssertTrue(app.staticTexts["ScheduledDose"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(try database.rows(in: "insulin_schedule_link"), 2)
    }

    @MainActor
    func testNoControlOfTheCardIsLargerThanAQuickEntryButton() {
        let app = launch()
        XCTAssertTrue(app.buttons["ScheduledDoseLog"].waitForExistence(timeout: 5))
        let entry = app.buttons["HomeEntry.intake"].frame
        for control in ["Log", "Adjust", "Dismiss", "Settings"] {
            let frame = app.buttons["ScheduledDose\(control)"].frame
            XCTAssertLessThanOrEqual(frame.width, entry.width, control)
            XCTAssertLessThanOrEqual(frame.height, entry.height, control)
        }
    }

    @MainActor
    func testAdjustOpensTheSheetOnTheDoseAndItsSaveRemovesTheCard() throws {
        let app = launch()
        XCTAssertTrue(app.buttons["ScheduledDoseAdjust"].waitForExistence(timeout: 5))
        app.buttons["ScheduledDoseAdjust"].tap()
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 5))
        let source = app.staticTexts["EntrySource"]
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        XCTAssertEqual(source.label, "scheduled basal")
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 15 U basal")

        // Closed, it leaves the card as it was.
        app.close(.entry("insulin"))
        XCTAssertTrue(app.staticTexts["ScheduledDose"].exists)

        app.buttons["ScheduledDoseAdjust"].tap()
        XCTAssertTrue(app.keyboards.keys["1"].waitForExistence(timeout: 5))
        app.keyboards.keys["1"].tap()
        app.keyboards.keys["2"].tap()
        app.buttons["EntrySave"].tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["ScheduledDose"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(try AppDatabase(directory: directory).rows(in: "insulin_schedule_link"), 1)
    }

    @MainActor
    func testTheSettingsControlShowsInsulinSettings() {
        let app = launch()
        XCTAssertTrue(app.buttons["ScheduledDoseSettings"].waitForExistence(timeout: 5))
        app.buttons["ScheduledDoseSettings"].tap()
        XCTAssertTrue(app.collectionViews["InsulinSettingsPage"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Settings"].isSelected)

        // It is a page of Settings like any other.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.collectionViews["SettingsPage"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Home"].tap()
        XCTAssertTrue(app.staticTexts["ScheduledDose"].waitForExistence(timeout: 5))
    }

    // MARK: The line for a low (15.2–15.6)

    @MainActor
    func testTheLowLineEntersAPresetAtTheLowsTime() throws {
        let app = launch()
        let line = app.buttons["LowLine"]
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        XCTAssertEqual(line.label, "low at 04:10 · add what you had")
        line.tap()
        XCTAssertTrue(app.entryPage("intake").waitForExistence(timeout: 5))
        let time = app.datePickers["EntryTime"]
        XCTAssertTrue(time.waitForExistence(timeout: 5), "the time it is stored at")
        XCTAssertTrue(time.buttons.matching(NSPredicate(format: "label CONTAINS '4:10'")).firstMatch.exists)

        app.buttons["Preset.Chips"].tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.entryPage.waitForExistence(timeout: 3), "too long ago for an insulin dose to be offered")
        XCTAssertTrue(line.waitForNonExistence(timeout: 5), "answered")

        app.tabBars.buttons["Records"].tap()
        XCTAssertTrue(record("intake", "40 g, quick add, 25 Aug 2026, 04:10", in: app).waitForExistence(timeout: 10))
    }

    /// The time is the low's until the user changes it (15.3), and the amount form keeps the change.
    @MainActor
    func testATimeChangedOnThePresetListIsTheAmountFormsToo() throws {
        let app = launch()
        XCTAssertTrue(app.buttons["LowLine"].waitForExistence(timeout: 5))
        app.buttons["LowLine"].tap()
        XCTAssertTrue(app.entryPage("intake").waitForExistence(timeout: 5))
        app.turnEntryTime(showing: "4:10", through: ["05"])

        app.buttons["EnterAmount"].tap()
        XCTAssertTrue(app.keyboards.keys["1"].waitForExistence(timeout: 5))
        app.keyboards.keys["1"].tap()
        app.keyboards.keys["5"].tap()
        app.buttons["EntrySave"].tap()
        XCTAssertTrue(app.entryPage("carbohydrate").waitForNonExistence(timeout: 5))
        app.tabBars.buttons["Records"].tap()
        XCTAssertTrue(record("intake", "15 g, manual, 25 Aug 2026, 05:10", in: app).waitForExistence(timeout: 10))
    }

    @MainActor
    func testNoeatRemovesTheLineForGood() throws {
        var app = launch()
        XCTAssertTrue(app.buttons["LowNoeat"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["LowNoeat"].label, "noeat")
        app.buttons["LowNoeat"].tap()
        XCTAssertTrue(app.buttons["LowLine"].waitForNonExistence(timeout: 5), "the low at 02:00 does not take its place")
        let database = try AppDatabase(directory: directory)
        XCTAssertEqual(try database.rows(in: "low_dismissal"), 1)
        XCTAssertEqual(try database.rows(in: "event"), 1, "it is no record")
        assertNothingWasRaised(in: app)

        app.terminate()
        app = launch()
        // The card is worked out with the lines, so once it shows they would too.
        XCTAssertTrue(app.staticTexts["ScheduledDose"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["LowLine"].exists)
    }

    // MARK: Helpers

    /// `time` is when the clock starts, and `schedules` the minutes of the day at which 15 U basal is
    /// due, each switched on at the start of that day.
    @MainActor
    private func launch(at time: String = "06:00", schedules: [Int] = [330]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launchEnvironment["MEDATA_NOW"] = "2026-08-25T\(time)"
        app.launchEnvironment["MEDATA_SEED"] = "low"
        app.launchEnvironment["MEDATA_NOTIFICATIONS"] = "denied"
        // Without the date, the day before's would be outstanding.
        let midnight = Calendar.current.date(from: DateComponents(year: 2026, month: 8, day: 25)) ?? .distantPast
        let doses = schedules.map {
            #"{"id":"\#(UUID().uuidString)","minuteOfDay":\#($0),"units":15,"kind":"basal","isOn":true,"effectiveFrom":\#(Int(midnight.timeIntervalSince1970) * 1000)}"#
        }
        app.launchEnvironment["MEDATA_SCHEDULES"] = "[\(doses.joined(separator: ","))]"
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 10))
        return app
    }

    /// The card comes to be `label`, and is still there two seconds later.
    @MainActor
    private func expectCard(_ label: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let card = app.staticTexts["ScheduledDose"]
        let shows = expectation(for: NSPredicate(format: "exists == true AND label == %@", label), evaluatedWith: card)
        XCTAssertEqual(XCTWaiter.wait(for: [shows], timeout: 5), .completed, "the next dose's card shows", file: file, line: line)
        XCTAssertFalse(card.waitForNonExistence(timeout: 2), "the next dose's card stays", file: file, line: line)
        XCTAssertEqual(card.label, label, file: file, line: line)
    }

    @MainActor
    private func enabled(_ button: String, in app: XCUIApplication) -> XCUIElement {
        let button = app.buttons[button]
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: button)], timeout: 5), .completed)
        return button
    }

    /// No alert of the app's or the system's, and no notification (15.5).
    @MainActor
    private func assertNothingWasRaised(in app: XCUIApplication) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertFalse(springboard.alerts.firstMatch.exists)
        XCTAssertFalse(springboard.descendants(matching: .any)["NotificationShortLookView"].exists)
    }

    @MainActor
    private func record(_ kind: String, _ start: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", "RecordRow.\(kind)", start)).firstMatch
    }

    @MainActor
    private func attachScreenshot(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
