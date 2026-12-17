import XCTest

final class PermissionTests: XCTestCase {
    @MainActor
    func testLaunchRaisesNoPermissionRequest() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["tab.home"].waitForExistence(timeout: 10))

        // A permission request is an alert the system shows over the app.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertFalse(springboard.alerts.firstMatch.waitForExistence(timeout: 3))
        XCTAssertEqual(app.alerts.count, 0)
    }
}
