import XCTest

/// Estimates of a stored capture on a phone, with the build's models and the camera running (training
/// 18.11). `make test-phone` sets `MEDATA_PHONE_ESTIMATES`, the number of estimates in a row, and puts
/// the capture in the trial copy. What was recorded is checked on the Mac, by `Config/scripts/test-phone.sh`,
/// as a test on a phone cannot read the app's files.
final class PhoneTests: XCTestCase {
    /// An estimate has to end within this.
    private static let longest: TimeInterval = 180

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func test1EstimatesInARowComplete() throws {
        let estimates = try estimates()
        let app = try launch()
        for number in 1...estimates {
            capture(in: app)
            let review = app.collectionViews["MealReviewPage"]
            XCTAssertTrue(review.waitForExistence(timeout: Self.longest), "estimate \(number) ended in a review")
            attachScreenshot(of: app, named: "Estimate \(number)")
            app.buttons["MealMenu"].tap()
            app.buttons["Discard"].tap()
            XCTAssertTrue(review.waitForNonExistence(timeout: 10))
        }
        openLog(in: app)
        XCTAssertEqual(rows("Estimate", in: app).count, estimates)
    }

    @MainActor
    func test2AnEstimateTheAppsEndCutShortIsInTheLogAtTheNextLaunch() throws {
        _ = try estimates()
        var app = try launch()
        openLog(in: app)
        let before = rows("Error", in: app).count
        capture(in: app)
        let step = app.staticTexts["CaptureStep"]
        expectation(for: NSPredicate(format: "label == 'Measuring'"), evaluatedWith: step)
        waitForExpectations(timeout: Self.longest)
        app.terminate()

        app = try launch()
        openLog(in: app)
        let row = rows("Error", in: app)
        expectation(for: NSPredicate(format: "count == %d", before + 1), evaluatedWith: row)
        waitForExpectations(timeout: 30)
        row.firstMatch.tap()
        let error = app.staticTexts["EntryRow.error"]
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertEqual(error.label, "Error, interrupted.volume.prepare")
    }

    private func estimates() throws -> Int {
        guard let number = ProcessInfo.processInfo.environment["MEDATA_PHONE_ESTIMATES"].flatMap(Int.init) else {
            throw XCTSkip("run on a phone, with make test-phone")
        }
        return number
    }

    @MainActor
    private func launch() throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-developerMode", "YES", "-capturePath", "oneView"]
        app.launchEnvironment = ["MEDATA_CAPTURE": "stored", "MEDATA_FAKE_SOURCES": "1", "MEDATA_NOTIFICATIONS": "denied"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 30))
        return app
    }

    /// Opens the capture page and takes the photo, answering the system's request for the camera the first time.
    @MainActor
    private func capture(in app: XCUIApplication) {
        app.tabBars.buttons["Capture"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["CapturePage"].waitForExistence(timeout: 5))
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        let shutter = app.buttons["CaptureShutter"]
        expectation(for: NSPredicate(format: "value == 'enabled'"), evaluatedWith: shutter)
        waitForExpectations(timeout: 60)
        shutter.tap()
    }

    @MainActor
    private func openLog(in app: XCUIApplication) {
        app.tabBars.buttons["Settings"].tap()
        app.collectionViews["SettingsPage"].buttons["SettingsRow.estimationLog"].tap()
        XCTAssertTrue(app.collectionViews["EstimationLogPage"].waitForExistence(timeout: 5))
    }

    /// The Estimation log's rows for one result.
    @MainActor
    private func rows(_ result: String, in app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(identifier: "EstimationLogRow").matching(NSPredicate(format: "label BEGINSWITH %@", result))
    }

    @MainActor
    private func attachScreenshot(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
