import AppIntentsTesting
import XCTest

/// Speak (voice 10.3): its link, its app-icon quick action and its intent each open the entry sheet already
/// listening, from a cold start and with the app running. The app hears `4 units bolus` in place of the
/// microphone, so a sheet that listened shows those words and then the insulin form holding them.
final class SpeakTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"
    private static let link = URL(string: "medata://speak")!

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    @MainActor
    func testTheLinkOpensTheSheetListeningFromAColdStart() {
        let app = hearing()
        app.open(Self.link)
        expectListened(app, after: "the link, cold")
        XCTAssertTrue(app.tabBars.buttons["Home"].exists)
    }

    @MainActor
    func testTheLinkOpensTheSheetListeningWithTheAppRunning() {
        let app = launched()
        XCUIDevice.shared.system.open(Self.link)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        expectListened(app, after: "the link, warm")
    }

    /// Over a sheet already open on the preset list, Speak changes nothing but to listen.
    @MainActor
    func testTheLinkListensOnASheetAlreadyOpen() throws {
        let app = launched()
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://entry/carbohydrate")))
        XCTAssertTrue(app.entryPage("intake").waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["EntryHeard"].exists, "a link to the sheet does not listen")
        XCUIDevice.shared.system.open(Self.link)
        expectListened(app, after: "the link over the sheet")
    }

    @MainActor
    func testTheQuickActionOpensTheSheetListeningFromAColdStart() {
        // The launch from the Home Screen carries no variable: the app hears what the launch before it was given.
        let app = launched()
        app.terminate()
        QuickAction.choose("Speak")
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        expectListened(app, after: "the quick action, cold")
    }

    @MainActor
    func testTheQuickActionOpensTheSheetListeningWithTheAppRunning() {
        let app = launched()
        QuickAction.choose("Speak")
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        expectListened(app, after: "the quick action, warm")
    }

    /// The intent is the one the control and the App Shortcut run. The system hands it to the app's scene.
    @MainActor
    func testTheIntentOpensTheSheetListeningFromAColdStart() async throws {
        let app = launched()
        app.terminate()
        try await Self.runIntent()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        expectListened(app, after: "the intent, cold")
    }

    @MainActor
    func testTheIntentOpensTheSheetListeningWithTheAppRunning() async throws {
        let app = launched()
        app.tabBars.buttons["Records"].tap()
        try await Self.runIntent()
        expectListened(app, after: "the intent, warm")
        app.close(.entry("insulin"))
        XCTAssertTrue(app.tabBars.buttons["Records"].isSelected, "the app kept its tab")
    }

    // MARK: Helpers

    private static func runIntent() async throws {
        try await IntentDefinitions(bundleIdentifier: "rtob.MeData").intents["SpeakIntent"].makeIntent().run()
    }

    /// The app as a first launch that hears `4 units bolus`, not yet started.
    @MainActor
    private func hearing() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launchEnvironment["MEDATA_DICTATION"] = "4 units bolus"
        return app
    }

    @MainActor
    private func launched() -> XCUIApplication {
        let app = hearing()
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 10))
        return app
    }

    /// The sheet shows the words heard with no tap on the microphone, and then the record they make.
    @MainActor
    private func expectListened(_ app: XCUIApplication, after cause: String) {
        XCTAssertTrue(app.staticTexts["EntryHeard"].waitForExistence(timeout: 10), "\(cause) listens")
        XCTAssertTrue(app.entryPage("insulin").waitForExistence(timeout: 10), cause)
        XCTAssertEqual(app.staticTexts["EntryHeard"].label, "4 units bolus", cause)
        XCTAssertEqual(app.textFields["EntryField.units"].value as? String, "4", cause)
        XCTAssertFalse(app.descendants(matching: .any)["CapturePage"].exists, cause)
    }
}
