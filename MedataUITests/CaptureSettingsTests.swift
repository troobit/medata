import XCTest

/// Settings › Capture and estimation's developer switches on the stub build (estimation 1.1, 4.18,
/// 4.19, 13.1, 13.9, 13.11, 13.12). The build ships no estimate order, so the default is in effect,
/// listing the methods the build carries. The fixed frame has depth, so `depth` is chosen unless the
/// user's order says otherwise.
final class CaptureSettingsTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"
    private let defaultOrder = ["depth", "fused", "scaled", "card", "stereo", "own"]

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    // MARK: The path (1.1, 13.1)

    @MainActor
    func testThePathSetInSettingsShowsOnTheCaptureSurfaceAndSurvivesARelaunch() {
        let app = XCUIApplication.meals(directory: directory)
        openCaptureSettings(in: app)
        let setting = app.segmentedControls["CapturePathSetting"]
        XCTAssertTrue(setting.buttons["1-VIEW"].isSelected, "1-view at first")
        setting.buttons["2-VIEW"].tap()
        XCTAssertTrue(setting.buttons["2-VIEW"].isSelected)

        app.tabBars.firstMatch.buttons["Capture"].tap()
        let control = app.segmentedControls["CapturePath"]
        XCTAssertTrue(control.waitForExistence(timeout: 5))
        XCTAssertTrue(control.buttons["2-VIEW"].isSelected, "the capture surface's control is the same value")

        app.terminate()
        let relaunched = XCUIApplication()
        relaunched.launchEnvironment["MEDATA_DIRECTORY"] = directory
        relaunched.launch()
        openCaptureSettings(in: relaunched)
        XCTAssertTrue(relaunched.segmentedControls["CapturePathSetting"].buttons["2-VIEW"].isSelected)
    }

    // MARK: Estimate order (4.18, 4.19, 13.12)

    @MainActor
    func testAMethodDraggedToTheTopIsChosenFromTheNextCaptureAndResetRestoresTheDefault() throws {
        let app = XCUIApplication.meals(directory: directory)
        openCaptureSettings(in: app)
        XCTAssertEqual(order(in: app), defaultOrder, "the build's methods in the order in effect")

        drag("own", above: "depth", in: app)
        XCTAssertEqual(order(in: app), ["own", "depth", "fused", "scaled", "card", "stereo"])

        app.openCapture()
        app.takeMeal()
        app.recordMeal()
        let database = try AppDatabase(directory: directory)
        XCTAssertEqual(try database.texts("SELECT chosen_method FROM meal"), ["own"])
        let recorded = try XCTUnwrap(try database.texts("SELECT estimate_order FROM meal").first)
        XCTAssertTrue(recorded.contains(#""setByUser":true"#), "the meal records that the user set the order: \(recorded)")

        openCaptureSettings(in: app)
        app.buttons["EstimateOrderReset"].tap()
        XCTAssertEqual(order(in: app), defaultOrder)

        app.openCapture()
        app.takeMeal()
        app.recordMeal()
        XCTAssertEqual(try database.texts("SELECT chosen_method FROM meal ORDER BY rowid"), ["own", "depth"])
    }

    // MARK: The developer switches (13.9, 13.11)

    @MainActor
    func testTheDeveloperSwitchesShowWhileDeveloperModeIsOnAreOffAtFirstAndCountOnlyWhileItIsOn() throws {
        let app = XCUIApplication.meals(directory: directory)
        let developerMode = app.switches["DeveloperModeSwitch"]
        openDeveloper(in: app)
        let (tilt, depth) = (app.switches["ObliqueTiltUnlocked"], app.switches["DepthSensorOff"])
        XCTAssertFalse(depth.exists, "not offered while developer mode is off")

        set(developerMode, on: true)
        XCTAssertTrue(depth.waitForExistence(timeout: 5))
        XCTAssertEqual(tilt.value as? String, "0")
        XCTAssertEqual(depth.value as? String, "0")
        set(depth, on: true)

        let before = Set(MealFiles.meals(in: directory))
        app.openCapture()
        app.takeMeal()
        app.recordMeal()
        let first = try XCTUnwrap(Set(MealFiles.meals(in: directory)).subtracting(before).first)
        XCTAssertTrue(MealFiles.files(of: first, in: directory).contains("top.heic"))
        XCTAssertFalse(MealFiles.files(of: first, in: directory).contains("top.depth"), "made as on a phone with no depth sensor")

        openDeveloper(in: app)
        set(developerMode, on: false)
        XCTAssertTrue(depth.waitForNonExistence(timeout: 5))

        let recorded = Set(MealFiles.meals(in: directory))
        app.openCapture()
        app.takeMeal()
        app.recordMeal()
        let second = try XCTUnwrap(Set(MealFiles.meals(in: directory)).subtracting(recorded).first)
        XCTAssertTrue(MealFiles.files(of: second, in: directory).contains("top.depth"), "no effect while developer mode is off")
    }

    /// `Model host` and its address show in the Developer slot while developer mode is on, off and
    /// empty at first (15.2). That they count only while developer mode is on is the app unit tests'.
    @MainActor
    func testModelHostAndItsAddressShowWhileDeveloperModeIsOnAndAreOffAtFirst() {
        let app = XCUIApplication.meals(directory: directory)
        let developerMode = app.switches["DeveloperModeSwitch"]
        openDeveloper(in: app)
        let (host, address) = (app.switches["ModelHost"], app.textFields["ModelHostAddress"])
        XCTAssertFalse(host.exists, "not offered while developer mode is off")
        XCTAssertFalse(address.exists)

        set(developerMode, on: true)
        XCTAssertTrue(host.waitForExistence(timeout: 5))
        XCTAssertEqual(host.value as? String, "0")
        XCTAssertTrue(address.exists)
        XCTAssertEqual(address.placeholderValue, "192.168.1.20:8791")
        address.tap()
        address.typeText("192.168.1.20:8791")
        XCTAssertEqual(address.value as? String, "192.168.1.20:8791")
        set(host, on: true)

        set(developerMode, on: false)
        XCTAssertTrue(host.waitForNonExistence(timeout: 5))
        XCTAssertFalse(address.exists)
    }

    /// With `Depth sensor off` the scale comes from a card in 2-view, so the shutter waits for one;
    /// 1-view looks for no card (2.1).
    @MainActor
    func testWithTheDepthSensorOffTwoViewWaitsForACardAndOneViewDoesNot() {
        let app = XCUIApplication.meals(directory: directory)
        turnDepthSensorOff(in: app)
        app.openCapture()
        let shutter = app.buttons["CaptureShutter"]
        app.segmentedControls["CapturePath"].buttons["2-VIEW"].tap()
        XCTAssertTrue(shutter.waitForValue("blocked"), "no card by the plate")
        shutter.tap()
        let status = app.staticTexts["CaptureStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 1))
        XCTAssertEqual(status.label, "No card in view")
        app.terminate()

        let carded = XCUIApplication.meals(directory: directory, environment: ["MEDATA_CAPTURE": "card"])
        turnDepthSensorOff(in: carded)
        carded.openCapture()
        carded.segmentedControls["CapturePath"].buttons["2-VIEW"].tap()
        XCTAssertTrue(carded.buttons["CaptureShutter"].waitForValue("ready"), "the card is seen")
    }

    // MARK: Support

    @MainActor
    private func turnDepthSensorOff(in app: XCUIApplication) {
        openDeveloper(in: app)
        set(app.switches["DeveloperModeSwitch"], on: true)
        let depth = app.switches["DepthSensorOff"]
        XCTAssertTrue(depth.waitForExistence(timeout: 5))
        set(depth, on: true)
    }

    @MainActor
    private func openCaptureSettings(in app: XCUIApplication) {
        app.tabBars.firstMatch.buttons["Settings"].tap()
        let page = app.collectionViews["CaptureSettingsPage"]
        if !page.waitForExistence(timeout: 2) {
            app.collectionViews["SettingsPage"].buttons["SettingsRow.capture"].tap()
        }
        XCTAssertTrue(page.waitForExistence(timeout: 5))
    }

    /// Opens the Developer page; a tap on the Settings tab while it shows may have popped it.
    @MainActor
    private func openDeveloper(in app: XCUIApplication) {
        app.tabBars.firstMatch.buttons["Settings"].tap()
        let toggle = app.switches["DeveloperModeSwitch"]
        if !toggle.waitForExistence(timeout: 2) {
            app.collectionViews["SettingsPage"].buttons["SettingsRow.developer"].tap()
        }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    }

    /// The methods listed, top to bottom.
    @MainActor
    private func order(in app: XCUIApplication) -> [String] {
        app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'EstimateOrder.'")).allElementsBoundByIndex
            .sorted { $0.frame.minY < $1.frame.minY }
            .map { String($0.identifier.dropFirst("EstimateOrder.".count)) }
    }

    /// Drags a row by its reorder control, at the row's trailing edge, to above another.
    @MainActor
    private func drag(_ method: String, above other: String, in app: XCUIApplication) {
        let row = { (name: String) in app.cells.containing(.staticText, identifier: "EstimateOrder.\(name)").firstMatch }
        let handle = row(method).coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
        let target = row(other).coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.1))
        handle.press(forDuration: 0.5, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.5)
    }

    /// Taps a `List` toggle's own switch and waits for its value.
    @MainActor
    private func set(_ toggle: XCUIElement, on: Bool) {
        toggle.switches.firstMatch.tap()
        let value = on ? "1" : "0"
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed, "\(toggle.identifier) is \(value)")
    }
}
