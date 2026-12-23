import XCTest

/// Start-up when the database cannot be opened (platform design, Error Handling). A Debug build
/// reads its data directory from `MEDATA_DIRECTORY`; nothing can be created under `/dev/null`.
final class StartupTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    @MainActor
    func testADatabaseThatCannotBeOpenedShowsTheMessageAndNothingElse() {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = "/dev/null/Medata"
        app.launch()

        XCTAssertTrue(app.staticTexts["Medata's data could not be opened."].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts.count, 1)
        XCTAssertEqual(app.buttons.count, 0)
        XCTAssertFalse(app.tabBars.firstMatch.exists)
    }

    /// As in a process the system started before the first unlock after a restart. A file where the
    /// data directory goes stands for the locked phone: nothing can be opened until it is removed.
    @MainActor
    func testADatabaseThatCouldNotBeOpenedAtLaunchIsOpenedWhenTheAppNextComesToTheForeground() throws {
        let app = try launchWithDataLocked()
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        try FileManager.default.removeItem(atPath: directory)
        app.activate()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Medata's data could not be opened."].exists)
    }

    /// The link that brings such a process to the foreground opens its page.
    @MainActor
    func testALinkThatBringsTheAppToTheForegroundOpensTheDatabaseAndItsPage() throws {
        let app = try launchWithDataLocked()
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        try FileManager.default.removeItem(atPath: directory)
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "medata://entry/glucose")))
        XCTAssertTrue(app.buttons["EntryClose"].waitForExistence(timeout: 10))
    }

    @MainActor
    private func launchWithDataLocked() throws -> XCUIApplication {
        try Data().write(to: URL(filePath: directory))
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launch()
        XCTAssertTrue(app.staticTexts["Medata's data could not be opened."].waitForExistence(timeout: 10))
        return app
    }
}
