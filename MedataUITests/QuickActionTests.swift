import XCTest

/// App-icon quick actions (platform 7.1, 7.2): each opens its destination as its link does, over
/// Home from a cold start and over the tab that was showing with the app running. The actions are
/// chosen on the Home Screen, through SpringBoard.
final class QuickActionTests: XCTestCase {
    private let actions: [(String, Shown)] = [
        ("Capture", .capture),
        ("Log dose", .entry("insulin")),
    ]

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testEachQuickActionOpensItsDestinationFromAColdStartOverHome() {
        let app = XCUIApplication()
        for (action, shown) in actions {
            app.terminate()
            QuickAction.choose(action)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), action)
            app.expect(shown, after: action)
            app.close(shown)
            XCTAssertTrue(app.tabBars.buttons["Home"].isSelected, "\(action) from a cold start is over Home")
        }
    }

    @MainActor
    func testEachQuickActionOpensItsDestinationWithTheAppRunning() {
        let app = XCUIApplication()
        app.launch()
        for (action, shown) in actions {
            app.tabBars.buttons["Records"].tap()
            XCTAssertTrue(app.descendants(matching: .any)["RecordsPage"].waitForExistence(timeout: 5))
            QuickAction.choose(action)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), action)
            app.expect(shown, after: action)
            app.close(shown)
            XCTAssertTrue(app.tabBars.buttons["Records"].isSelected, "after \(action) the tab is Records")
            XCTAssertTrue(app.descendants(matching: .any)["RecordsPage"].exists)
        }
    }
}
