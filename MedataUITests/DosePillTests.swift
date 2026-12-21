import SQLite3
import XCTest

/// The suggested dose on the carbohydrate amount form, and its working (dosing 6.1–6.4, 6.7, 7.9,
/// 7.12). Each test has a data directory of its own, and a Debug build given
/// `MEDATA_INSULIN_SETTINGS` starts with a ratio of 10.0 g/U all day, so a dose is the same at any
/// hour. `MEDATA_SEED=dose` writes two intakes with no bolus: 20 g four hours ago and 60 g two hours ago.
final class DosePillTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    @MainActor
    func testThePillFollowsEachKeystrokeAndIsAbsentWithNoAmount() throws {
        let app = try openAmountForm(seed: nil)
        let pill = app.buttons["DosePill"]
        XCTAssertFalse(pill.exists, "nothing is suggested for no amount")

        for (key, dose) in [("6", "1 U"), ("2", "6 U"), ("Delete", "1 U")] {
            app.keyboards.keys[key].tap()
            XCTAssertTrue(pill.waitForExistence(timeout: 5), key)
            XCTAssertTrue(pill.wait(for: \.label, toEqual: dose, timeout: 5), "\(key) shows \(pill.label), not \(dose)")
        }
        app.keyboards.keys["Delete"].tap()
        XCTAssertTrue(pill.waitForNonExistence(timeout: 5))

        app.keyboards.keys["4"].tap()
        XCTAssertTrue(pill.waitForExistence(timeout: 5))
        XCTAssertEqual(pill.label, "0 U", "0.4 U is shown as none")
    }

    /// The syringe and the units, with no colour of its own where there is no tier (6.3, 6.4).
    @MainActor
    func testThePillHoldsTheSyringeAndTheUnitsAndIsNeutral() throws {
        let app = try openAmountForm(seed: nil)
        type("62", in: app)
        let pill = app.buttons["DosePill"]
        XCTAssertTrue(pill.waitForExistence(timeout: 5))

        XCTAssertEqual(pill.label, "6 U")
        XCTAssertEqual(pill.images.allElementsBoundByIndex.map(\.identifier), ["syringe"])
        XCTAssertEqual(pill.staticTexts.allElementsBoundByIndex.map(\.label), ["6 U"])
        XCTAssertEqual(StatusColour.of(pill), .none)
    }

    @MainActor
    func testATapShowsTheWorkingOfTheSameDoseAndWritesNothing() throws {
        let app = try openAmountForm(seed: nil)
        type("62", in: app)
        let pill = app.buttons["DosePill"]
        XCTAssertTrue(pill.waitForExistence(timeout: 5))
        let changes = try DatabaseChanges(directory: directory)
        let before = try changes.count()

        pill.tap()

        let page = app.collectionViews["DoseWorkingPage"]
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertEqual(line("result", in: page).label, "6.2 → \(pill.label)")
        XCTAssertTrue(line("coverage", in: page).label.hasPrefix("Meal coverage, 6.2, 62 g · 10.0 g/U"))
        XCTAssertEqual(try changes.count(), before)

        app.buttons["DoseWorkingClose"].tap()
        XCTAssertTrue(page.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.textFields["EntryField.carbs"].value as? String, "62", "the amount is still there")
    }

    /// The form holds an amount that is not saved, so it stays, and the insulin mode opens when it
    /// closes (platform 6.10).
    @MainActor
    func testANoBolusLineOverATypedAmountOpensTheInsulinModeWhenTheFormCloses() throws {
        let app = try openAmountForm(seed: "dose")
        type("62", in: app)
        let page = openWorking(in: app)
        page.swipeUp()      // to full height, where every line is drawn

        let lines = page.buttons.matching(identifier: "WorkingLine.unbolused")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines.element(boundBy: 0).label.hasPrefix("no bolus recorded for 20 g at "))
        XCTAssertTrue(lines.element(boundBy: 1).label.hasPrefix("no bolus recorded for 60 g at "))
        lines.element(boundBy: 1).tap()

        XCTAssertTrue(page.waitForNonExistence(timeout: 5), "the working closes")
        XCTAssertEqual(app.textFields["EntryField.carbs"].value as? String, "62")
        app.buttons["EntrySave"].tap()
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 10))
    }

    /// An edit that has changed nothing holds nothing, so the insulin mode opens at once.
    @MainActor
    func testANoBolusLineOverAStoredIntakeOpensTheInsulinMode() throws {
        let app = launch(seed: "dose")
        app.tabBars.buttons["Records"].tap()
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'RecordRow.intake' AND label BEGINSWITH '60 g'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        // 6.0 for the 60 g and 0.9 for the 20 g eaten two hours before it.
        let pill = app.buttons["DosePill"]
        XCTAssertTrue(pill.waitForExistence(timeout: 10))
        XCTAssertEqual(pill.label, "7 U")
        let page = openWorking(in: app)
        XCTAssertEqual(line("result", in: page).label, "6.0 + 0.9 = 6.9 → 7 U")

        page.buttons["WorkingLine.unbolused"].tap()

        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 10))
        XCTAssertFalse(page.exists)
    }

    /// The preset editor shares the form and shows no dose: a preset is not eaten yet (6.1).
    @MainActor
    func testThePresetEditorShowsNoDose() throws {
        let app = launch(seed: nil)
        try openEntry("carbohydrate", in: app)
        app.buttons["PresetsAdd"].tap()
        let carbs = app.collectionViews["PresetEditorPage"].textFields["EntryField.carbs"]
        XCTAssertTrue(carbs.waitForExistence(timeout: 5))
        carbs.tap()
        carbs.typeText("62")
        XCTAssertEqual(carbs.value as? String, "62")
        XCTAssertFalse(app.buttons["DosePill"].waitForExistence(timeout: 2))
    }

    // MARK: Helpers

    @MainActor
    private func launch(seed: String?) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_SEED"] = seed
        app.launchEnvironment["MEDATA_INSULIN_SETTINGS"] = #"{"ratios":{"overnight":100,"breakfast":100,"lunch":100,"dinner":100}}"#
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func openEntry(_ mode: String, in app: XCUIApplication) throws {
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://entry/\(mode)")))
        XCTAssertTrue(app.entryPage.waitForExistence(timeout: 10), mode)
    }

    /// A launch on the amount form of a new entry, with the number pad showing.
    @MainActor
    private func openAmountForm(seed: String?) throws -> XCUIApplication {
        let app = launch(seed: seed)
        try openEntry("carbohydrate", in: app)
        app.buttons["EnterAmount"].tap()
        XCTAssertTrue(app.keyboards.keys["1"].waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    private func type(_ digits: String, in app: XCUIApplication) {
        for digit in digits {
            app.keyboards.keys[String(digit)].tap()
        }
    }

    @MainActor
    private func openWorking(in app: XCUIApplication) -> XCUIElement {
        XCTAssertTrue(app.buttons["DosePill"].waitForExistence(timeout: 5))
        app.buttons["DosePill"].tap()
        let page = app.collectionViews["DoseWorkingPage"]
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertTrue(line("coverage", in: page).waitForExistence(timeout: 5))
        return page
    }

    @MainActor
    private func line(_ kind: String, in page: XCUIElement) -> XCUIElement {
        page.descendants(matching: .any)["WorkingLine.\(kind)"]
    }
}

/// Whether anything has been written to the app's database, from a connection of the test's own:
/// SQLite's `data_version` moves on at each commit made through any other connection.
private final class DatabaseChanges {
    private struct Unreadable: Error {}

    private var database: OpaquePointer?

    init(directory: String) throws {
        guard sqlite3_open_v2("\(directory)/medata.sqlite", &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw Unreadable() }
    }

    deinit {
        sqlite3_close(database)
    }

    func count() throws -> Int64 {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, "PRAGMA data_version", -1, &statement, nil) == SQLITE_OK, sqlite3_step(statement) == SQLITE_ROW else {
            throw Unreadable()
        }
        return sqlite3_column_int64(statement, 0)
    }
}
