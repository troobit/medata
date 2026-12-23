import XCTest

/// Settings › Capture and the two developer switches (estimation 13.1, 13.9, 13.11, 13.12; tasks 21).
final class CaptureSettingsTests: MealTestCase {
    @MainActor
    func testThePathSetInSettingsShowsOnTheCaptureSurfaceAndSurvivesARelaunch() throws {
        var app = try launch()
        XCTAssertTrue(app.segmentedControls["CapturePath"].buttons["1-VIEW"].isSelected)
        app.buttons["CaptureClose"].tap()

        openCaptureSettings(in: app)
        let setting = app.segmentedControls["CapturePathSetting"]
        XCTAssertTrue(setting.buttons["1-VIEW"].isSelected)
        setting.buttons["2-VIEW"].tap()
        try openCapture(in: app)
        XCTAssertTrue(app.segmentedControls["CapturePath"].buttons["2-VIEW"].isSelected)

        app.terminate()
        app = try launch(resettingDefaults: false)
        XCTAssertTrue(app.segmentedControls["CapturePath"].buttons["2-VIEW"].isSelected)
        app.buttons["CaptureClose"].tap()
        openCaptureSettings(in: app)
        XCTAssertTrue(app.segmentedControls["CapturePathSetting"].buttons["2-VIEW"].isSelected)
    }

    @MainActor
    func testAMethodDraggedToTheTopIsTheChosenMethodOfTheNextCaptureAndResetRestoresTheDefault() throws {
        let app = try launch()
        app.buttons["CaptureClose"].tap()
        openCaptureSettings(in: app)
        XCTAssertEqual(order(in: app), ["depth", "fused", "scaled", "card", "stereo", "own"])
        XCTAssertFalse(app.buttons["EstimateOrderReset"].isEnabled)

        // The rows drag with no further tap.
        let handles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reorder'")).allElementsBoundByIndex.sorted { $0.frame.minY < $1.frame.minY }
        XCTAssertEqual(handles.count, 6)
        handles[5].press(forDuration: 0.6, thenDragTo: handles[0])
        XCTAssertEqual(order(in: app), ["own", "depth", "fused", "scaled", "card", "stereo"])

        try openCapture(in: app)
        capture(in: app)
        record(in: app).tap()
        _ = mealRow(in: app)
        XCTAssertEqual(try database().text("SELECT chosen_method FROM meal"), "own")
        let recorded = try XCTUnwrap(database().text("SELECT estimate_order FROM meal"))
        XCTAssertTrue(recorded.contains(#""setByUser":true"#), recorded)

        openCaptureSettings(in: app)
        XCTAssertEqual(order(in: app), ["own", "depth", "fused", "scaled", "card", "stereo"])
        app.buttons["EstimateOrderReset"].tap()
        XCTAssertEqual(order(in: app), ["depth", "fused", "scaled", "card", "stereo", "own"])
        XCTAssertFalse(app.buttons["EstimateOrderReset"].isEnabled)

        try openCapture(in: app)
        capture(in: app)
        record(in: app).tap()
        _ = mealRow(in: app)
        XCTAssertEqual(try database().text("SELECT chosen_method FROM meal ORDER BY rowid DESC"), "depth")
        XCTAssertTrue(try XCTUnwrap(database().text("SELECT estimate_order FROM meal ORDER BY rowid DESC")).contains(#""setByUser":false"#))
    }

    @MainActor
    func testTheDeveloperSwitchesShowOnlyWithDeveloperModeOnAndAreOffByDefault() throws {
        let app = try launch()
        app.buttons["CaptureClose"].tap()
        expectCoverClosed(in: app)
        app.tabBars.buttons["Settings"].tap()
        app.collectionViews["SettingsPage"].buttons["SettingsRow.developer"].tap()
        let mode = app.switches["DeveloperModeSwitch"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        XCTAssertEqual(mode.value as? String, "0")
        XCTAssertFalse(app.switches["ObliqueTiltUnlockedSwitch"].exists)
        XCTAssertFalse(app.switches["DepthSensorOffSwitch"].exists)

        mode.switches.firstMatch.tap()
        for name in ["ObliqueTiltUnlockedSwitch", "DepthSensorOffSwitch"] {
            XCTAssertTrue(app.switches[name].waitForExistence(timeout: 5), name)
            XCTAssertEqual(app.switches[name].value as? String, "0", name)
        }
        XCTAssertEqual(app.switches["ObliqueTiltUnlockedSwitch"].label, "Oblique tilt unlocked")
        XCTAssertEqual(app.switches["DepthSensorOffSwitch"].label, "Depth sensor off")
    }

    @MainActor
    private func openCaptureSettings(in app: XCUIApplication) {
        expectCoverClosed(in: app)
        XCTAssertTrue(app.tabBars.buttons["Settings"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Settings"].tap()
        let row = app.collectionViews["SettingsPage"].buttons["SettingsRow.capture"]
        if row.waitForExistence(timeout: 3) { row.tap() }
        XCTAssertTrue(app.collectionViews["CaptureSettingsPage"].waitForExistence(timeout: 5))
    }

    /// The methods of `Estimate order`, top to bottom.
    @MainActor
    private func order(in app: XCUIApplication) -> [String] {
        app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'EstimateOrder.'")).allElementsBoundByIndex
            .sorted { $0.frame.minY < $1.frame.minY }.map(\.label)
    }
}
