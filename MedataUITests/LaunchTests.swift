import XCTest

final class LaunchTests: XCTestCase {
    @MainActor
    func testAppLaunchesToTheForeground() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
    }
}
