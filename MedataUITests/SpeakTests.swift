import AppIntentsTesting
import XCTest

/// Speak opens the entry sheet listening (voice 10.3): by its link, its app-icon quick action and its
/// intent, with the app running and from a cold start.
///
/// The system starts the app itself for the quick action and the intent, without `MEDATA_DICTATION`.
/// From a cold start they are therefore checked by the request for the microphone, which nothing but
/// listening makes.
final class SpeakTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    @MainActor
    func testTheLinkListensFromAColdStart() throws {
        let app = configured()
        app.open(try XCTUnwrap(URL(string: "medata://speak")))
        expectHeard(by: app)
    }

    @MainActor
    func testTheLinkListensWithTheAppRunning() throws {
        let app = configured()
        app.launch()
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://speak")))
        expectHeard(by: app)

        // The sheet left and opened by hand is not listening.
        app.close(.entry("insulin"))
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://entry/carbohydrate")))
        app.expect(.entry("intake"), after: "carbohydrate")
        XCTAssertEqual(app.buttons["DictateControl"].label, "Dictate")

        // Over the sheet already open.
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://speak")))
        expectHeard(by: app)
    }

    @MainActor
    func testTheQuickActionListens() {
        let app = configured()
        app.launch()
        app.chooseQuickAction("Speak")
        expectHeard(by: app)

        app.terminate()
        app.resetAuthorizationStatus(for: .microphone)
        app.chooseQuickAction("Speak")
        expectAskedForTheMicrophone(app)
    }

    @MainActor
    func testTheIntentListens() async throws {
        let app = configured()
        app.launch()
        try await speak()
        expectHeard(by: app)

        app.terminate()
        app.resetAuthorizationStatus(for: .microphone)
        try await speak()
        expectAskedForTheMicrophone(app)
    }

    // MARK: Helpers

    @MainActor
    private func configured() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launchEnvironment["MEDATA_DICTATION"] = "4 units bolus"
        return app
    }

    /// Runs the intent as the system does for the control, Siri and the Action button.
    @MainActor
    private func speak() async throws {
        try await IntentDefinitions(bundleIdentifier: "rtob.MeData").intents["SpeakIntent"].makeIntent().run()
    }

    @MainActor
    private func expectHeard(by app: XCUIApplication, line: UInt = #line) {
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 20), "the words heard are a dose", line: line)
        XCTAssertEqual(app.staticTexts["SpokenSentence"].label, "“4 units bolus”", line: line)
        XCTAssertEqual(app.textFields["EntryField.units"].value as? String, "4", line: line)
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 4 U bolus", line: line)
    }

    @MainActor
    private func expectAskedForTheMicrophone(_ app: XCUIApplication, line: UInt = #line) {
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = system.alerts.matching(NSPredicate(format: "label CONTAINS 'microphone'")).firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 20), line: line)
        alert.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.entryPage("intake").waitForExistence(timeout: 5), line: line)
        app.terminate()
    }
}
