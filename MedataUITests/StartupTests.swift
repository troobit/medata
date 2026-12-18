import XCTest

/// Start-up when the database cannot be opened (platform design, Error Handling). A Debug build
/// reads its data directory from `MEDATA_DIRECTORY`; nothing can be created under `/dev/null`.
final class StartupTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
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
}
