import XCTest

/// No permission is requested at launch (platform 3.4). Access is reset first, so a request made
/// at launch would show as a system alert or cover Home.
final class PermissionTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testLaunchingRaisesNoPermissionRequest() {
        let app = XCUIApplication()
        for resource: XCUIProtectedResource in [.camera, .microphone, .photos, .bluetooth, .health, .localNetwork] {
            app.resetAuthorizationStatus(for: resource)
        }
        app.launch()

        // The glucose at the top of Home; a request at launch would cover it.
        let home = app.buttons["HomeGlucose"]
        XCTAssertTrue(home.waitForExistence(timeout: 10))
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertFalse(springboard.alerts.firstMatch.waitForExistence(timeout: 3), "no system permission alert")
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertTrue(home.isHittable, "nothing covers Home")
    }
}
