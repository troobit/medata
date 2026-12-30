import AppIntentsTesting
import XCTest

/// The recording tools and the card's intents run by the system, as Siri and a shortcut run them (voice
/// 1.1, 2.4, 5.1, 5.2): what reaches the database of the app that is running. What they say is checked in
/// `MedataTests/RecordingToolTests`.
final class ToolTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"
    private let definitions = IntentDefinitions(bundleIdentifier: "rtob.MeData")

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    @MainActor
    func testADoseIsRecordedWithTheAppBehindAnotherAndUndone() async throws {
        let app = launch()
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10) || app.state == .runningBackgroundSuspended)

        let kinds = definitions.enums["InsulinKindSpoken"]
        try await definitions.intents["AddInsulinDoseIntent"].makeIntent(units: 4, kind: kinds.makeCase("bolus")).run()
        try await definitions.intents["AddInsulinDoseIntent"].makeIntent(units: 12, kind: kinds.makeCase("basal"), time: "twenty minutes ago").run()
        let database = try AppDatabase(directory: directory)
        let doses = "SELECT group_concat(CAST(value AS INTEGER) || ' ' || kind || ' ' || mark, ', ') FROM (SELECT * FROM event ORDER BY seq)"
        XCTAssertEqual(try database.text(doses), "4 bolus manual, 12 basal manual")
        XCTAssertNotEqual(app.state, .runningForeground, "nothing is opened")

        try await definitions.intents["UndoLastRecordIntent"].makeIntent().run()
        XCTAssertEqual(try database.text(doses), "4 bolus manual", "the last one recorded goes, though the other is later")
    }

    @MainActor
    func testAFigureAReadingAndAnActivityAreRecorded() async throws {
        _ = launch()
        try await definitions.intents["AddCarbohydrateIntent"].makeIntent(grams: 40, name: "Toast").run()
        try await definitions.intents["RecordGlucoseIntent"].makeIntent(value: 6.4).run()
        let kinds = definitions.enums["ActivityKindSpoken"]
        try await definitions.intents["RecordActivityIntent"].makeIntent(kind: kinds.makeCase("water polo"), minutes: 60).run()
        let database = try AppDatabase(directory: directory)
        XCTAssertEqual(
            try database.text("SELECT group_concat(CAST(value AS INTEGER) || ' ' || coalesce(kind, json_extract(detail, '$.food')), ', ') FROM event"),
            "40 Toast, 60 water polo"
        )
        XCTAssertEqual(try database.text("SELECT value || ' ' || kind || ' ' || mark FROM reading"), "6.4 bgl manual")
    }

    @MainActor
    func testAdjustOpensTheEditorOnItsRecordAndNothingForOneRemoved() async throws {
        let app = launch(seed: "timeline")
        let dose = try XCTUnwrap(try AppDatabase(directory: directory).text("SELECT id FROM event WHERE kind = 'bolus'"))
        try await definitions.intents["AdjustRecordIntent"].makeIntent(record: UUID().uuidString).run()
        XCTAssertTrue(app.descendants(matching: .any)["RecordsPage"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.entryPage.waitForExistence(timeout: 2), "nothing opens for a record that has gone")

        app.tabBars.buttons["Home"].tap()
        XCUIDevice.shared.press(.home)
        try await definitions.intents["AdjustRecordIntent"].makeIntent(record: dose).run()
        XCTAssertTrue(app.entryPage.waitForExistence(timeout: 10))
        app.expect(.entry("insulin"), after: "Adjust")
        XCTAssertTrue(app.staticTexts["12"].exists || app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS '12'")).firstMatch.exists)
    }

    @MainActor
    private func launch(seed: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launchEnvironment["MEDATA_SEED"] = seed
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 10))
        return app
    }
}
