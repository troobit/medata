import XCTest

final class StartUpTests: XCTestCase {
    @MainActor
    func testStorageThatFailedToOpenShowsOnlyTheMessage() {
        let app = XCUIApplication()
        // No directory can be created under a device file, so `Storage.init` throws.
        app.launchArguments = ["-storageDirectory", "/dev/null/Medata"]
        app.launch()

        XCTAssertTrue(app.staticTexts["Medata's data could not be opened."].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts.count, 1)
        XCTAssertEqual(app.buttons.count, 0)
        XCTAssertEqual(app.tabBars.count, 0)
    }
}
