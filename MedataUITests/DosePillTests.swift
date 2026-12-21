import SQLite3
import XCTest

/// The dose pill on the carbohydrate amount form and the working it opens (dosing 6.1, 6.2, 6.4,
/// 6.7, 7.12). Each test has a data directory of its own and starts with every ratio set to
/// 10.0 g/U, so the dose for a typed amount is the same at any time of day.
final class DosePillTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    @MainActor
    func testThePillFollowsEachKeystrokeAndIsNotDrawnWithNoAmount() throws {
        let app = try launchOnTheAmountForm(seed: nil)
        let pill = app.buttons["DosePill"]
        XCTAssertFalse(pill.exists, "no amount, no pill")

        // 4 g is 0.4 U, which rounds to none.
        app.keyboards.keys["4"].tap()
        XCTAssertTrue(pill.waitForExistence(timeout: 5))
        XCTAssertEqual(pill.label, "0 U")
        app.keyboards.keys["Delete"].tap()
        XCTAssertTrue(pill.waitForNonExistence(timeout: 5), "the amount is empty again")

        for (digit, units) in [("6", "1 U"), ("0", "6 U"), ("0", "60 U")] {
            app.keyboards.keys[digit].tap()
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'DosePill' AND label == %@", units)).firstMatch.waitForExistence(timeout: 5), units)
        }
    }

    @MainActor
    func testThePillHoldsTheSyringeAndTheUnitsOnlyAndIsNeutral() throws {
        let app = try launchOnTheAmountForm(seed: nil)
        app.keyboards.keys["6"].tap()
        app.keyboards.keys["0"].tap()
        let pill = app.buttons["DosePill"]
        XCTAssertTrue(pill.waitForExistence(timeout: 5))

        XCTAssertEqual(pill.label, "6 U")
        XCTAssertEqual(pill.images.count, 1)
        XCTAssertEqual(pill.images.firstMatch.identifier, "syringe")
        XCTAssertEqual(pill.staticTexts.allElementsBoundByIndex.map(\.label), ["6 U"])
        XCTAssertEqual(StatusColour.of(pill), .none, "no tier, no tint")
    }

    @MainActor
    func testATapShowsTheWorkingWithTheSameFigureAndWritesNothing() throws {
        let app = try launchOnTheAmountForm(seed: nil)
        app.keyboards.keys["6"].tap()
        app.keyboards.keys["0"].tap()
        let pill = app.buttons["DosePill"]
        XCTAssertTrue(pill.waitForExistence(timeout: 5))

        let database = try ChangeCounter(path: "\(directory)/medata.sqlite")
        let before = database.value
        pill.tap()

        let page = app.collectionViews["DoseWorkingPage"]
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertEqual(page.staticTexts["DoseWorking.result"].label, "6.0 → 6 U")
        XCTAssertTrue(page.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '60 g · '")).firstMatch.exists)
        XCTAssertTrue(page.staticTexts["no target"].exists)
        XCTAssertEqual(database.value, before, "the tap wrote nothing")

        app.buttons["DoseWorkingClose"].tap()
        XCTAssertTrue(page.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.textFields["EntryField.carbs"].value as? String, "60", "the form keeps its amount")
        XCTAssertEqual(database.value, before)
    }

    /// The form holds a typed amount, so the insulin mode opens once it has been closed (platform 6.10).
    @MainActor
    func testANoBolusRecordedLineOpensTheInsulinMode() throws {
        let app = try launchOnTheAmountForm(seed: "dose")
        app.keyboards.keys["6"].tap()
        app.keyboards.keys["0"].tap()
        let pill = app.buttons["DosePill"]
        XCTAssertTrue(pill.waitForExistence(timeout: 5))
        let units = pill.label
        pill.tap()

        let page = app.collectionViews["DoseWorkingPage"]
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertTrue(page.staticTexts["DoseWorking.result"].label.hasSuffix("→ \(units)"), "the sheet shows the pill's figure")
        let line = page.buttons["DoseWorking.unbolused"]
        XCTAssertTrue(line.label.hasPrefix("no bolus recorded for 30 g at "), line.label)
        line.tap()

        if page.exists {
            app.buttons["DoseWorkingClose"].tap()
        }
        XCTAssertTrue(page.waitForNonExistence(timeout: 5))
        // The insulin mode takes the carbohydrate form's place as it closes.
        if app.entryPage("carbohydrate").exists {
            app.buttons["EntryClose"].tap()
        }
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 5))
    }

    // MARK: Helpers

    /// A first launch with the carbohydrate amount form open and its number pad showing.
    @MainActor
    private func launchOnTheAmountForm(seed: String?) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_SEED"] = seed
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launchEnvironment["MEDATA_INSULIN_SETTINGS"] = #"{"ratios":{"overnight":100,"breakfast":100,"lunch":100,"dinner":100}}"#
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 10))
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://entry/carbohydrate")))
        XCTAssertTrue(app.buttons["EnterAmount"].waitForExistence(timeout: 5))
        app.buttons["EnterAmount"].tap()
        XCTAssertTrue(app.entryPage("carbohydrate").waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.keys["6"].waitForExistence(timeout: 5))
        return app
    }
}

/// SQLite's `data_version` on a connection of the test's own, kept open: it changes when, and only
/// when, another connection commits a change to the database.
private final class ChangeCounter {
    private var connection: OpaquePointer?

    init(path: String) throws {
        guard sqlite3_open_v2(path, &connection, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadUnknown)
        }
    }

    deinit {
        sqlite3_close(connection)
    }

    var value: Int32 {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(connection, "PRAGMA data_version", -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW else { return -1 }
        return sqlite3_column_int(statement, 0)
    }
}
