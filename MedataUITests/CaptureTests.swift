import XCTest

/// The capture page on the stub build, where `FixedFrameSource` gives the frames: the food 35 cm
/// away, tracking established and the phone level (estimation sections 1, 2 and 7). `MEDATA_CAPTURE`
/// changes the frames and `MEDATA_ESTIMATE` scripts the outcomes. The copy is what is under test,
/// so chips, hints and labels are read as text.
final class CaptureTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: Live camera (1.1, 1.3, 1.4)

    @MainActor
    func testThePathControlIsOneViewAtFirstAndKeptAcrossALaunch() {
        let app = openCapture()
        let path = app.segmentedControls["CapturePath"]
        XCTAssertTrue(path.waitForExistence(timeout: 5))
        XCTAssertEqual(path.buttons.allElementsBoundByIndex.map(\.label), ["1-VIEW", "2-VIEW"])
        XCTAssertTrue(path.buttons["1-VIEW"].isSelected)
        XCTAssertEqual(app.staticTexts["CaptureAwaited"].label, "1-VIEW")

        path.buttons["2-VIEW"].tap()
        XCTAssertTrue(path.buttons["2-VIEW"].isSelected)
        XCTAssertEqual(app.staticTexts["CaptureAwaited"].label, "2-VIEW · NADIR")

        app.terminate()
        let relaunched = openCapture(reset: false)
        XCTAssertTrue(relaunched.segmentedControls["CapturePath"].buttons["2-VIEW"].isSelected)
    }

    @MainActor
    func testTheTelemetryAndTheLevelFollowTheTilt() {
        let level = openCapture()
        XCTAssertTrue(level.staticTexts["CaptureTelemetry"].waitForExistence(timeout: 5))
        XCTAssertTrue(waitForLabel("tilt 0.0° · dist 35 cm", of: level.staticTexts["CaptureTelemetry"]))
        XCTAssertEqual(element("CaptureLevel", in: level).value as? String, "on target")
        level.terminate()

        let tilted = openCapture(capture: "tilt=6.5,distance=412")
        XCTAssertTrue(waitForLabel("tilt 6.5° · dist 41 cm", of: tilted.staticTexts["CaptureTelemetry"]))
        XCTAssertEqual(element("CaptureLevel", in: tilted).value as? String, "off target")
    }

    // MARK: Shutter (2.2, 2.3, 2.5, 2.6)

    @MainActor
    func testAShutterTapShowsEstimatingWithOnlyCloseThenTheReview() {
        let app = openCapture(estimate: "wait=3")
        let shutter = readyShutter(in: app)
        shutter.doubleTap()

        XCTAssertTrue(app.staticTexts["CaptureEstimating"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["CaptureEstimating"].label, "Estimating")
        XCTAssertEqual(app.staticTexts["CaptureStep"].label, "Finding food")
        XCTAssertFalse(shutter.exists)
        XCTAssertFalse(app.segmentedControls["CapturePath"].exists)
        XCTAssertFalse(element("CaptureTorch", in: app).exists)
        XCTAssertFalse(app.staticTexts["CaptureTelemetry"].exists)
        XCTAssertTrue(app.buttons["CaptureClose"].isHittable)

        XCTAssertTrue(element("MealReviewPage", in: app).waitForExistence(timeout: 30), "the review opens with no tap")
    }

    @MainActor
    func testABlockedTapShowsItsChipForASecondAndAHalfAndChangesNothingElse() {
        let app = openCapture(capture: "distance=200")
        let shutter = app.buttons["CaptureShutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForValue("blocked", of: shutter))
        XCTAssertFalse(app.staticTexts["CaptureStatus"].exists)

        shutter.tap()
        let status = app.staticTexts["CaptureStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 1))
        XCTAssertEqual(status.label, "too close")
        XCTAssertTrue(status.waitForNonExistence(timeout: 3), "the chip goes after 1.5 seconds")
        XCTAssertFalse(app.staticTexts["CaptureEstimating"].exists)
        XCTAssertTrue(app.segmentedControls["CapturePath"].buttons["1-VIEW"].isSelected)
        XCTAssertEqual(app.staticTexts["CaptureAwaited"].label, "1-VIEW")
    }

    // MARK: Refusals (7.2, 7.3)

    @MainActor
    func testEachRefusalShowsItsChipAndHint() {
        let cases: [(chip: String, hint: String)] = [
            ("too tilted", "Target 25°"),
            ("tracking lost", "Retake second photo"),
            ("no food", "Show the meal clearly"),
            ("no surface", "Use a flat surface"),
            ("uneven surface", "Use a flat surface"),
            ("no scale", "Use two-view mode"),
            ("no card", "Lay a card by the plate"),
            ("no volume", "Retake the photo"),
            ("error", "out of memory"),
            ("error", "no reason given"),
        ]
        let app = openCapture(
            estimate: "tooTilted,trackingLost,noFood,noSurface,unevenSurface,noScale,noCard,noVolume,error=out of memory,error"
        )
        for (chip, hint) in cases {
            readyShutter(in: app).tap()
            XCTAssertTrue(element("RefusalChip", in: app).waitForExistence(timeout: 10), chip)
            XCTAssertEqual(element("RefusalChip", in: app).label, chip)
            XCTAssertEqual(element("RefusalHint", in: app).label, hint, chip)
            XCTAssertTrue(app.buttons["RefusalRetry"].exists, chip)
            XCTAssertTrue(app.buttons["RefusalTwoView"].exists, "\(chip) in 1-view")
            app.buttons["RefusalCancel"].tap()
            XCTAssertTrue(element("RefusalChip", in: app).waitForNonExistence(timeout: 5), chip)
            XCTAssertEqual(app.staticTexts["CaptureAwaited"].label, "1-VIEW")
        }
    }

    @MainActor
    func testTwoViewAndRetryReturnToTheLiveCameraAtTheTopDown() {
        let app = openCapture(estimate: "noScale,noFood")
        readyShutter(in: app).tap()
        XCTAssertTrue(app.buttons["RefusalTwoView"].waitForExistence(timeout: 10))
        app.buttons["RefusalTwoView"].tap()
        XCTAssertTrue(app.segmentedControls["CapturePath"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.segmentedControls["CapturePath"].buttons["2-VIEW"].isSelected)
        XCTAssertEqual(app.staticTexts["CaptureAwaited"].label, "2-VIEW · NADIR")

        readyShutter(in: app).tap()
        XCTAssertTrue(waitForLabel("2-VIEW · OBLIQUE · Target 25°", of: app.staticTexts["CaptureAwaited"]))
        XCTAssertTrue(element("CaptureHeldTop", in: app).exists)
        readyShutter(in: app).tap()
        XCTAssertTrue(element("RefusalChip", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(element("RefusalChip", in: app).label, "no food")
        XCTAssertFalse(app.buttons["RefusalTwoView"].exists, "2-view is offered for a 1-view capture only")

        app.buttons["RefusalRetry"].tap()
        XCTAssertTrue(waitForLabel("2-VIEW · NADIR", of: app.staticTexts["CaptureAwaited"]))
        XCTAssertFalse(element("CaptureHeldTop", in: app).exists)
    }

    // MARK: 2-view (1.2, 2.4, 4.16, 7.1, 8.3)

    /// With a card by the plate: the top-down photo first, then the oblique beside the held top-down,
    /// the torch as set throughout, and the meal recorded with both photos and the card's corners.
    @MainActor
    func testTwoViewTakesTheTopDownThenTheObliqueAndRecordsBothPhotosAndTheCard() throws {
        let directory = "/tmp/medata-ui-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let app = XCUIApplication.meals(directory: directory, environment: ["MEDATA_CAPTURE": "card"])
        app.openCapture()
        app.segmentedControls["CapturePath"].buttons["2-VIEW"].tap()
        XCTAssertTrue(waitForLabel("2-VIEW · NADIR", of: app.staticTexts["CaptureAwaited"]))
        let torch = element("CaptureTorch", in: app)
        XCTAssertEqual(torch.value as? String, "off")
        torch.tap()
        XCTAssertTrue(waitForValue("on", of: torch))

        readyShutter(in: app).tap()
        XCTAssertTrue(waitForLabel("2-VIEW · OBLIQUE · Target 25°", of: app.staticTexts["CaptureAwaited"]))
        XCTAssertTrue(element("CaptureHeldTop", in: app).exists)
        XCTAssertEqual(torch.value as? String, "on", "the torch is kept between the photos")

        readyShutter(in: app).tap()
        XCTAssertTrue(app.mealReview.waitForExistence(timeout: 60), "the review opens with no tap")
        app.recordMeal()

        let meal = try XCTUnwrap(MealFiles.meals(in: directory).first)
        let files = MealFiles.files(of: meal, in: directory)
        for file in ["top.heic", "oblique.heic", "oblique.mask.png", "card.json"] {
            XCTAssertTrue(files.contains(file), "\(file) in \(files)")
        }
        let card = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "\(directory)/meals/\(meal)/card.json")))
        let corners = try XCTUnwrap(card as? [String: [String: Double]])
        XCTAssertEqual(corners["topLeft"], ["x": 16, "y": 16])
        XCTAssertEqual(corners["topRight"], ["x": 138, "y": 16])
        XCTAssertEqual(corners["bottomRight"], ["x": 138, "y": 93])
        XCTAssertEqual(corners["bottomLeft"], ["x": 16, "y": 93])
    }

    /// Tracking lost after the top-down photo refuses the oblique; `Retry` returns to the oblique with
    /// the top-down kept, as the session has not restarted (7.1, 7.3).
    @MainActor
    func testTrackingLostBetweenThePhotosRefusesAndRetryKeepsTheTopDown() {
        let app = openCapture(capture: "lose")
        app.segmentedControls["CapturePath"].buttons["2-VIEW"].tap()
        readyShutter(in: app).tap()
        XCTAssertTrue(waitForLabel("2-VIEW · OBLIQUE · Target 25°", of: app.staticTexts["CaptureAwaited"]))

        readyShutter(in: app).tap()
        XCTAssertTrue(element("RefusalChip", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(element("RefusalChip", in: app).label, "tracking lost")
        XCTAssertEqual(element("RefusalHint", in: app).label, "Retake second photo")

        app.buttons["RefusalRetry"].tap()
        XCTAssertTrue(waitForLabel("2-VIEW · OBLIQUE · Target 25°", of: app.staticTexts["CaptureAwaited"]))
        XCTAssertTrue(element("CaptureHeldTop", in: app).exists, "the top-down is kept")
    }

    // MARK: Access and closing (1.7, 2.7)

    @MainActor
    func testCameraAccessDeniedDisablesTheControlsAndKeepsClose() {
        let app = openCapture(capture: "denied")
        XCTAssertTrue(app.staticTexts["Camera access denied"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Open Settings"].exists)
        XCTAssertFalse(app.buttons["CaptureShutter"].isEnabled)
        XCTAssertFalse(app.segmentedControls["CapturePath"].buttons["2-VIEW"].isEnabled)
        XCTAssertFalse(element("CaptureTorch", in: app).isEnabled)

        app.buttons["CaptureClose"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["CapturePage"].waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testClosingDuringAnEstimateLeavesTheLiveCameraAtTheNextOpening() {
        let app = openCapture(estimate: "wait=4")
        readyShutter(in: app).tap()
        XCTAssertTrue(app.staticTexts["CaptureEstimating"].waitForExistence(timeout: 5))
        app.buttons["CaptureClose"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["CapturePage"].waitForNonExistence(timeout: 5))

        app.tabBars.firstMatch.buttons["Capture"].tap()
        XCTAssertTrue(app.buttons["CaptureShutter"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["CaptureEstimating"].exists)
        // Past the abandoned estimate's wait, nothing it would have given appears.
        XCTAssertFalse(element("MealReviewPage", in: app).waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["CaptureShutter"].exists)
    }

    // MARK: Support

    /// Launches with no stored settings unless `reset` is false, and opens the capture cover.
    @MainActor
    private func openCapture(capture: String? = nil, estimate: String? = nil, reset: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        if reset { app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1" }
        if let capture { app.launchEnvironment["MEDATA_CAPTURE"] = capture }
        if let estimate { app.launchEnvironment["MEDATA_ESTIMATE"] = estimate }
        app.launch()
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10))
        tabBar.buttons["Capture"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["CapturePage"].waitForExistence(timeout: 5))
        return app
    }

    /// The shutter, once the gate lets it fire.
    @MainActor
    private func readyShutter(in app: XCUIApplication) -> XCUIElement {
        let shutter = app.buttons["CaptureShutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForValue("ready", of: shutter), "the shutter is ready")
        return shutter
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor
    private func waitForLabel(_ label: String, of element: XCUIElement) -> Bool {
        wait(for: NSPredicate(format: "label == %@", label), on: element)
    }

    @MainActor
    private func waitForValue(_ value: String, of element: XCUIElement) -> Bool {
        wait(for: NSPredicate(format: "value == %@", value), on: element)
    }

    @MainActor
    private func wait(for predicate: NSPredicate, on element: XCUIElement) -> Bool {
        XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)], timeout: 5) == .completed
    }
}
