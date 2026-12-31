import XCTest

/// The Records page (records 8.1, 8.5, 9.1–9.7, 10.1–10.6, 10.11). Each test has a data directory
/// of its own, and a Debug build given `MEDATA_SEED` fills it at launch: `timeline` holds one
/// record of each kind and a run of 31 `cgm` readings on 25 August 2026, `long` sixty intakes, and
/// `dates` one record today, two on the 16th of last month and one on its 14th.
final class RecordsTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    @MainActor
    func testEachTypeShowsItsValueLineAndItsDateAndTime() {
        let app = launch(seed: "timeline")
        let rows = [
            ("meal", "47 g carbs · ≈ 214 g, 25 Aug 2026, 14:32"),
            ("intake", "30 g, manual, 25 Aug 2026, 14:00"),
            ("intake", "17 g · 2.2 std, quick add, 25 Aug 2026, 13:50"),
            ("insulin", "12 U, Bolus, 25 Aug 2026, 13:40"),
            ("run", "cgm · 31 readings, 25 Aug 2026, 11:10 – 11:40"),
            ("bgl", "6.2 mmol/L, bgl, 25 Aug 2026, 11:00"),
            ("activity", "Walk 45 min, 25 Aug 2026, 10:50"),
            ("cgm", "5.5 mmol/L, cgm, 25 Aug 2026, 10:40"),
            ("insulin", "20 U, Basal, 25 Aug 2026, 10:30"),
            ("bgl", "7.1 mmol/L, bgl, 25 Aug 2026, 10:20"),
        ]
        for (kind, label) in rows {
            XCTAssertTrue(row(kind, label, in: app).exists, label)
        }
        // Newest first: each row is below the one before it.
        let tops = rows.map { row($0.0, $0.1, in: app).frame.minY }
        XCTAssertEqual(tops, tops.sorted())
        XCTAssertEqual(rowCount(in: app), rows.count)
    }

    /// `Adjust` on a spoken record's card hands the record to the Records page (voice 5.1). `MEDATA_ADJUST_RECORD`
    /// stands for the hand-over, which the card makes outside the app.
    @MainActor
    func testAdjustOpensTheEditorOnTheRecordHandedOver() throws {
        launch(seed: "timeline").terminate()
        let id = try XCTUnwrap(try AppDatabase(directory: directory).text("SELECT id FROM event WHERE type = 'insulin' AND kind = 'basal'"))

        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_ADJUST_RECORD"] = "event:\(id)"
        app.launch()
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 10), "the editor opens with no tap")
        XCTAssertTrue(app.tabBars.buttons["Records"].isSelected)
        XCTAssertEqual(app.textFields["EntryField.units"].value as? String, "20")
        XCTAssertTrue(app.segmentedControls["EntryInsulinKind"].buttons["Basal"].isSelected)
        XCTAssertFalse(app.buttons["EntryModeMenu"].exists, "it is the editor of a stored record")
        XCTAssertFalse(app.buttons["EntryDictate"].exists)
    }

    @MainActor
    func testAdjustOnARecordAlreadyRemovedOpensNothing() {
        launch(seed: "timeline").terminate()

        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_ADJUST_RECORD"] = "event:\(UUID().uuidString)"
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["RecordsPage"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.tabBars.buttons["Records"].isSelected)
        Thread.sleep(forTimeInterval: 2)
        XCTAssertFalse(app.entryPage.exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    @MainActor
    func testTheFilterSurvivesARelaunchAndChangesItsControl() {
        var app = launch(seed: "timeline")
        let filter = app.buttons["RecordsFilter"]
        XCTAssertEqual(filter.label, "Filter")

        toggle(["cgm", "Carbs"], in: app)

        XCTAssertEqual(filter.label, "Filter, on")
        XCTAssertTrue(row("run", in: app).waitForNonExistence(timeout: 5))
        XCTAssertFalse(row("intake", in: app).exists)
        XCTAssertFalse(row("cgm", in: app).exists)
        XCTAssertEqual(rowCount(in: app), 6)

        app.terminate()
        app = launch(seed: nil, firstLaunch: false)
        XCTAssertEqual(app.buttons["RecordsFilter"].label, "Filter, on")
        XCTAssertEqual(rowCount(in: app), 6)
        XCTAssertFalse(row("run", in: app).exists)

        // The line under the title names what is hidden, and goes when nothing is.
        let hidden = app.staticTexts["Carbs and cgm hidden"]
        XCTAssertTrue(hidden.exists)
        toggle(["cgm", "Carbs"], in: app)
        XCTAssertEqual(app.buttons["RecordsFilter"].label, "Filter")
        XCTAssertTrue(row("run", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(hidden.exists)
    }

    @MainActor
    func testARunOpensAndCloses() {
        let app = launch(seed: "timeline")
        let run = row("run", in: app)
        XCTAssertEqual(run.value as? String, "Collapsed")

        run.tap()
        XCTAssertTrue(row("cgm", "8.0 mmol/L, cgm, 25 Aug 2026, 11:40", in: app).waitForExistence(timeout: 5))
        XCTAssertEqual(run.value as? String, "Open")
        XCTAssertTrue(row("cgm", "7.9 mmol/L, cgm, 25 Aug 2026, 11:39", in: app).exists, "listed in place under it")

        run.tap()
        XCTAssertTrue(row("cgm", "8.0 mmol/L, cgm, 25 Aug 2026, 11:40", in: app).waitForNonExistence(timeout: 5))
        XCTAssertEqual(run.value as? String, "Collapsed")
    }

    @MainActor
    func testWithNothingRecordedThePageShowsNoRecords() {
        let app = launch(seed: nil)
        XCTAssertTrue(app.staticTexts["No records"].waitForExistence(timeout: 5))
        XCTAssertEqual(rowCount(in: app), 0)
    }

    @MainActor
    func testWithEveryTypeOfRecordSwitchedOffThePageShowsNoRecords() {
        let app = launch(seed: "long")
        toggle(["Carbs"], in: app)
        XCTAssertTrue(app.staticTexts["No records"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testAMealRowPushesMealDetailAndAnUneditableRowOpensNothing() {
        let app = launch(seed: "timeline")
        // A `cgm` reading and a reading from a meter are not editable (8.1).
        for label in ["5.5 mmol/L, cgm, 25 Aug 2026, 10:40", "7.1 mmol/L, bgl, 25 Aug 2026, 10:20"] {
            app.staticTexts[label].firstMatch.tap()
            XCTAssertFalse(app.entryPage.waitForExistence(timeout: 1), label)
        }

        row("meal", in: app).tap()
        XCTAssertTrue(app.collectionViews["MealDetailPage"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(row("meal", in: app).waitForExistence(timeout: 5))
    }

    @MainActor
    func testAnEditableRowOpensItsEditorAndClosingItChangesNothing() {
        let app = launch(seed: "timeline")
        let editable = [
            ("intake", "30 g, manual, 25 Aug 2026, 14:00", "carbohydrate"),
            ("insulin", "12 U, Bolus, 25 Aug 2026, 13:40", "insulin"),
            ("bgl", "6.2 mmol/L, bgl, 25 Aug 2026, 11:00", "glucose"),
            ("activity", "Walk 45 min, 25 Aug 2026, 10:50", "activity"),
        ]
        for (kind, label, mode) in editable {
            row(kind, label, in: app).tap()
            XCTAssertTrue(app.entryPage(mode).waitForExistence(timeout: 5), label)
            XCTAssertFalse(app.buttons["EntryModeMenu"].exists, "\(mode): no mode menu")
            XCTAssertFalse(app.buttons["Preset.Chips"].exists, "\(mode): no preset list")
            XCTAssertFalse(app.buttons["EnterAmount"].exists, "\(mode): no preset list")
            XCTAssertFalse(app.buttons["EntrySaveAndAddPreset"].exists, "\(mode): no preset action")
            app.buttons["EntryClose"].tap()
            XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        }

        // Changed in the editor and closed without saving (8.5).
        row("insulin", "12 U, Bolus, 25 Aug 2026, 13:40", in: app).tap()
        XCTAssertTrue(app.keyboards.keys["7"].waitForExistence(timeout: 5))
        app.keyboards.keys["7"].tap()
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 7 U bolus")
        app.buttons["EntryClose"].tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row("insulin", "12 U, Bolus, 25 Aug 2026, 13:40", in: app).exists)
        XCTAssertEqual(rowCount(in: app), 10)
    }

    @MainActor
    func testASavedEditShowsOnItsRowWithNoFurtherAction() {
        let app = launch(seed: "timeline")
        row("insulin", "12 U, Bolus, 25 Aug 2026, 13:40", in: app).tap()
        XCTAssertTrue(app.keyboards.keys["7"].waitForExistence(timeout: 5))
        app.keyboards.keys["7"].tap()
        app.buttons["EntrySave"].tap()
        XCTAssertTrue(app.entryPage.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row("insulin", "7 U, Bolus, 25 Aug 2026, 13:40", in: app).waitForExistence(timeout: 5))
        XCTAssertEqual(rowCount(in: app), 10)
    }

    /// With the list scrolled, a record that arrives above leaves the top row where it is (9.5).
    @MainActor
    func testARecordInsertedAboveLeavesTheScrolledListWhereItIs() throws {
        let app = launch(seed: "long")
        let list = app.descendants(matching: .any)["RecordsPage"]
        list.swipeUp()
        list.swipeUp()
        // Rows are found by their own text, so each frame is that record's and not a reused cell's.
        let middle = (1...60).map { intake($0, in: app) }.filter { $0.exists && $0.frame.minY > 250 && $0.frame.maxY < 650 }
        let top = try XCTUnwrap(middle.first, "a row is showing")
        let bottom = try XCTUnwrap(middle.last)
        XCTAssertFalse(intake(1, in: app).isHittableIfExists, "the list is scrolled away from its top")
        let (topFrame, bottomFrame) = (top.frame, bottom.frame)

        // A preset tap writes an intake at this instant, which is newer than every row.
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://entry/carbohydrate")))
        XCTAssertTrue(app.buttons["Preset.Chips"].waitForExistence(timeout: 5))
        app.buttons["Preset.Chips"].tap()
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 10), "the insulin form follows a new intake")
        app.close(.entry("insulin"))
        sleep(1)

        XCTAssertEqual(top.frame, topFrame)
        XCTAssertEqual(bottom.frame, bottomFrame)

        // The record did arrive: it is the first row once the list is back at its top.
        let arrived = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '40 g, quick add'")).firstMatch
        for _ in 0..<6 where !arrived.isHittableIfExists {
            list.swipeDown(velocity: .fast)
        }
        XCTAssertTrue(arrived.exists)
        XCTAssertLessThan(arrived.frame.minY, intake(1, in: app).frame.minY)
    }

    // MARK: Deletion (10.1–10.6, 10.11)

    @MainActor
    func testASwipeShowsDeleteAndOnlyItsTapDeletes() {
        let app = launch(seed: "timeline")
        let intake = row("intake", "30 g, manual, 25 Aug 2026, 14:00", in: app)

        // A full swipe, from one edge of the row to the other, deletes nothing.
        intake.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: intake.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)))
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(intake.exists)

        app.buttons["Delete"].tap()
        XCTAssertTrue(intake.waitForNonExistence(timeout: 5), "deleted with no confirmation")
        XCTAssertEqual(rowCount(in: app), 9)

        // A reading has the swipe as well.
        let reading = row("bgl", "7.1 mmol/L, bgl, 25 Aug 2026, 10:20", in: app)
        reading.swipeLeft()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5))
        app.buttons["Delete"].tap()
        XCTAssertTrue(reading.waitForNonExistence(timeout: 5))
        XCTAssertEqual(rowCount(in: app), 8)

        // A collapsed row offers no swipe. The drag ends inside the row, which takes it as a tap.
        row("run", in: app).swipeLeft()
        XCTAssertFalse(app.buttons["Delete"].waitForExistence(timeout: 2))
    }

    @MainActor
    func testMarkedRowsAreCountedAndDeletedAfterAConfirmationNamingTheirNumber() {
        let app = launch(seed: "timeline")
        let delete = app.buttons["RecordsDeleteMarked"]
        let intake = row("intake", "30 g, manual, 25 Aug 2026, 14:00", in: app)
        app.buttons["Select"].tap()
        XCTAssertEqual(delete.label, "Delete (0)")
        XCTAssertFalse(delete.isEnabled)

        // A collapsed row stands for every reading in it; a tap in Select opens nothing.
        row("run", in: app).tap()
        XCTAssertEqual(delete.label, "Delete (31)")
        XCTAssertEqual(row("run", in: app).value as? String, "Collapsed, Marked")
        intake.tap()
        XCTAssertEqual(delete.label, "Delete (32)")
        XCTAssertFalse(app.entryPage.exists)

        // Switching a type off clears the marks on its records.
        toggle(["cgm"], in: app)
        XCTAssertEqual(delete.label, "Delete (1)")
        toggle(["cgm"], in: app)
        XCTAssertEqual(row("run", in: app).value as? String, "Collapsed, Not marked")

        app.buttons["Select All"].tap()
        XCTAssertTrue(delete.wait(for: \.label, toEqual: "Delete (40)", timeout: 5))
        app.buttons["Deselect All"].tap()
        XCTAssertEqual(delete.label, "Delete (0)")

        // One record: the noun is singular. The system shows the dialog as a popover with no
        // Cancel button; a tap outside it cancels, and deletes nothing.
        intake.tap()
        delete.tap()
        XCTAssertTrue(confirmation("Delete 1 Record", in: app).waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(confirmation("Delete 1 Record", in: app).waitForNonExistence(timeout: 5))
        XCTAssertEqual(delete.label, "Delete (1)")
        XCTAssertEqual(rowCount(in: app), 10)
        delete.tap()
        confirmation("Delete 1 Record", in: app).tap()
        XCTAssertTrue(intake.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Select"].waitForExistence(timeout: 5), "Select ends with the deletion")
        XCTAssertEqual(rowCount(in: app), 9)

        // Several: Select All marks only the types switched on.
        toggle(["Insulin"], in: app)
        app.buttons["Select"].tap()
        app.buttons["Select All"].tap()
        XCTAssertTrue(delete.wait(for: \.label, toEqual: "Delete (37)", timeout: 5))
        delete.tap()
        confirmation("Delete 37 Records", in: app).tap()
        XCTAssertTrue(app.staticTexts["No records"].waitForExistence(timeout: 5))
        toggle(["Insulin"], in: app)
        XCTAssertEqual(rowCount(in: app), 2, "the two doses were not marked")
    }

    @MainActor
    func testDeleteByDateCountsTheRecordsOfItsDatesAndDeletesThem() throws {
        let app = launch(seed: "dates")
        XCTAssertEqual(rowCount(in: app), 4)
        // Every type is counted whatever the filter.
        toggle(["bgl"], in: app)
        app.buttons["RecordsMenu"].tap()
        app.buttons["Delete by Date…"].tap()
        let count = app.buttons["DeleteByDateCount"]
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        XCTAssertTrue(count.wait(for: \.label, toEqual: "Delete 1 Record", timeout: 5), "today alone")

        // From the 15th of last month: the two records of its 16th join the count.
        app.datePickers["DeleteFrom"].tap()
        app.buttons["Previous Month"].tap()
        let day = app.buttons.matching(NSPredicate(format: "label CONTAINS ' 15' OR label BEGINSWITH '15 '")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        day.tap()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "Delete 3 Records", timeout: 5))
        // Closes the calendar.
        app.navigationBars["Delete by Date"].tap()
        XCTAssertTrue(app.buttons["Previous Month"].waitForNonExistence(timeout: 5))

        count.tap()
        let confirm = confirmation("Delete 3 Records", in: app)
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(count.waitForNonExistence(timeout: 5), "the sheet closes")
        toggle(["bgl"], in: app)
        XCTAssertEqual(rowCount(in: app), 1)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '4 g, manual'")).firstMatch.exists)
    }

    @MainActor
    func testDeleteAllRecordsDeletesEveryTypeWhateverTheFilter() {
        let app = launch(seed: "timeline")
        toggle(["Carbs", "cgm"], in: app)
        app.buttons["RecordsMenu"].tap()
        app.buttons["Delete All Records…"].tap()
        XCTAssertTrue(confirmation("Delete 40 Records", in: app).waitForExistence(timeout: 5))
        confirmation("Delete 40 Records", in: app).tap()
        XCTAssertTrue(app.staticTexts["No records"].waitForExistence(timeout: 5))
        toggle(["Carbs", "cgm"], in: app)
        XCTAssertTrue(app.staticTexts["No records"].exists)
        XCTAssertEqual(rowCount(in: app), 0)
    }

    @MainActor
    func testAFailedDeleteSaysSoAndRemovesNothing() {
        let app = launch(seed: "timeline", refusingDeletes: true)
        row("intake", "30 g, manual, 25 Aug 2026, 14:00", in: app).swipeLeft()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.alerts["Delete failed"].waitForExistence(timeout: 5))
        app.alerts.buttons.firstMatch.tap()
        XCTAssertTrue(row("intake", "30 g, manual, 25 Aug 2026, 14:00", in: app).exists)
        XCTAssertEqual(rowCount(in: app), 10)

        app.buttons["RecordsMenu"].tap()
        app.buttons["Delete All Records…"].tap()
        confirmation("Delete 40 Records", in: app).tap()
        XCTAssertTrue(app.alerts["Delete failed"].waitForExistence(timeout: 5))
        app.alerts.buttons.firstMatch.tap()
        XCTAssertEqual(rowCount(in: app), 10)
    }

    // MARK: Save as quick-add (voice 9.1)

    @MainActor
    func testSaveAsQuickAddOnAnIntakesRowIsFilledWithItsNameAndOneTapSavesIt() throws {
        let app = launch(seed: "timeline")
        let name = quickAddName(of: row("intake", "30 g, manual, 25 Aug 2026, 14:00", in: app), in: app)
        XCTAssertEqual(name.value as? String, "Muffin")
        app.alerts.buttons["Save"].tap()

        XCTAssertEqual(rowCount(in: app), 10, "the record stays")
        try expectPreset("Muffin", grams: 30, in: app)
    }

    @MainActor
    func testSaveAsQuickAddOnAMealsRowIsFilledWithItsFoodsAndOneTapSavesIt() throws {
        let app = launch(seed: "timeline")
        let name = quickAddName(of: row("meal", in: app), in: app)
        XCTAssertEqual(name.value as? String, "White rice + Chicken")
        app.alerts.buttons["Save"].tap()

        XCTAssertFalse(app.descendants(matching: .any)["MealDetailPage"].exists, "the row was not opened")
        try expectPreset("White rice + Chicken", grams: 47, in: app)
    }

    @MainActor
    func testSaveAsQuickAddIsDisabledForAnEmptyNameAndOfferedOnMealsAndIntakesOnly() {
        let app = launch(seed: "timeline")
        // The intake has no name of its own.
        let name = quickAddName(of: row("intake", "17 g · 2.2 std, quick add, 25 Aug 2026, 13:50", in: app), in: app)
        XCTAssertEqual(name.value as? String, "Name", "empty, so its placeholder")
        let save = app.alerts.buttons["Save"]
        XCTAssertFalse(save.isEnabled)
        name.typeText("A")
        XCTAssertTrue(save.isEnabled)
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))

        // A row with no swipe takes the drag as a tap, which does nothing on a meter's reading and marks in `Select`.
        row("bgl", "7.1 mmol/L, bgl, 25 Aug 2026, 10:20", in: app).swipeRight()
        XCTAssertFalse(app.buttons["Save as quick-add"].waitForExistence(timeout: 2), "a reading is no quick add")

        app.buttons["RecordsSelect"].tap()
        row("meal", in: app).swipeRight()
        XCTAssertFalse(app.buttons["Save as quick-add"].waitForExistence(timeout: 2), "no swipe in Select")
    }

    // MARK: Helpers

    /// Swipes the row, taps `Save as quick-add`, and gives the alert's name field.
    @MainActor
    private func quickAddName(of row: XCUIElement, in app: XCUIApplication) -> XCUIElement {
        row.swipeRight()
        let action = app.buttons["Save as quick-add"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.exists, "the swipe alone asks nothing")
        action.tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        return name
    }

    /// The quick add is among the presets of the carbohydrate form, with its grams.
    @MainActor
    private func expectPreset(_ name: String, grams: Int, in app: XCUIApplication) throws {
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://entry/carbohydrate")))
        let preset = app.buttons["Preset.\(name)"]
        XCTAssertTrue(preset.waitForExistence(timeout: 10))
        XCTAssertTrue(preset.label.contains("\(grams) g"), preset.label)
    }

    /// Launches on the Records tab. A first launch clears the stored settings, the filter with them.
    @MainActor
    private func launch(seed: String?, firstLaunch: Bool = true, refusingDeletes: Bool = false, adjusting record: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_ADJUST_RECORD"] = record
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_SEED"] = seed
        app.launchEnvironment["MEDATA_REFUSE_DELETES"] = refusingDeletes ? "1" : nil
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = firstLaunch ? "1" : nil
        app.launch()
        app.tabBars.buttons["Records"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["RecordsPage"].waitForExistence(timeout: 10))
        return app
    }

    /// The row of one kind (`meal`, `intake`, `insulin`, `activity`, `bgl`, `cgm` or `run`), with
    /// this label where one is given.
    @MainActor
    private func row(_ kind: String, _ label: String? = nil, in app: XCUIApplication) -> XCUIElement {
        let rows = app.descendants(matching: .any).matching(identifier: "RecordRow.\(kind)")
        guard let label else { return rows.firstMatch }
        return rows.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// The action of a delete confirmation. The dialog holds its button twice, and `Delete by
    /// Date…` has a control of the same label.
    @MainActor
    private func confirmation(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != 'DeleteByDateCount'", label)).firstMatch
    }

    /// The `long` set's intake of `grams`.
    @MainActor
    private func intake(_ grams: Int, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(grams) g, manual")).firstMatch
    }

    @MainActor
    private func rowCount(in app: XCUIApplication) -> Int {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'RecordRow.'")).count
    }

    /// Switches filter items on or off. The menu lists all six; a tap outside closes it. A tap
    /// made while the menu is still opening can land on another item, so each waits for it to settle.
    @MainActor
    private func toggle(_ titles: [String], in app: XCUIApplication) {
        for title in titles {
            if !app.buttons[title].exists {
                app.buttons["RecordsFilter"].tap()
            }
            for item in ["Meals", "Carbs", "Insulin", "bgl", "cgm", "Activity"] {
                XCTAssertTrue(app.buttons[item].waitForExistence(timeout: 5), item)
            }
            let item = app.buttons[title]
            var frame = CGRect.null
            while item.frame != frame {
                frame = item.frame
                Thread.sleep(forTimeInterval: 0.3)
            }
            item.tap()
            Thread.sleep(forTimeInterval: 0.5)
        }
        if app.buttons["Activity"].exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap()
        }
        XCTAssertTrue(app.buttons["Activity"].waitForNonExistence(timeout: 5))
    }
}

private extension XCUIElement {
    @MainActor var isHittableIfExists: Bool { exists && isHittable }
}
