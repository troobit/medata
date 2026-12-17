import XCTest

final class QuickActionTests: XCTestCase {
    /// Each app-icon quick action by its title, with the page it shows and the entry mode that page names.
    private static let actions: [(title: String, page: String, mode: String?)] = [
        ("Capture", "page.capture", nil),
        ("Log dose", "page.entry", "Insulin")
    ]

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testEachQuickActionOpensItsDestinationFromAColdStart() {
        let app = XCUIApplication()
        // Launched once so the app is installed with its icon on the Home Screen.
        app.launch()
        for action in Self.actions {
            app.terminate()
            choose(action.title)
            assertShows(action, in: app)

            // A surface opened from a cold start is over Home.
            app.buttons["close"].tap()
            XCTAssertTrue(app.buttons["tab.home"].waitForExistence(timeout: 5), action.title)
            XCTAssertTrue(app.buttons["tab.home"].isSelected, action.title)
        }
    }

    @MainActor
    func testEachQuickActionOpensItsDestinationFromAWarmStart() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["tab.records"].waitForExistence(timeout: 10))
        app.buttons["tab.records"].tap()

        for action in Self.actions {
            XCUIDevice.shared.press(.home)
            choose(action.title)
            assertShows(action, in: app)

            // The app was not started again: the tab chosen before is still the one showing.
            app.buttons["close"].tap()
            XCTAssertTrue(app.buttons["tab.records"].waitForExistence(timeout: 5), action.title)
            XCTAssertTrue(app.buttons["tab.records"].isSelected, action.title)
        }
    }

    /// Holds the app's icon on the Home Screen and picks the quick action with this title.
    @MainActor
    private func choose(_ title: String) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCUIDevice.shared.press(.home)
        let icon = springboard.icons["Medata"].firstMatch
        XCTAssertTrue(icon.waitForExistence(timeout: 10))
        // The icon is on a later page when the first is full.
        for _ in 0..<3 where !icon.isHittable { springboard.swipeLeft() }
        icon.press(forDuration: 1.2)
        let action = springboard.buttons[title].firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 5), title)
        action.tap()
    }

    @MainActor
    private func assertShows(_ action: (title: String, page: String, mode: String?), in app: XCUIApplication) {
        let page = app.staticTexts[action.page]
        XCTAssertTrue(page.waitForExistence(timeout: 10), action.title)
        if let mode = action.mode { XCTAssertEqual(page.label, mode, action.title) }
    }
}
