import XCTest

/// The capture page on the stub build (estimation 1, 2 and 7). The simulator has no camera, so the
/// page takes its frames from one fixed frame: straight down at the stub models' disc of rice from
/// 35 cm. `MEDATA_CAPTURE` changes the frame or what the estimate comes to; `Medata/App/DebugCapture.swift`
/// lists its options. Each test has a data directory of its own.
final class CaptureTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    // MARK: The path control (1.1)

    @MainActor
    func testThePathControlIs1ViewAtFirstUseAndSurvivesARelaunch() throws {
        var app = try launch()
        let path = app.segmentedControls["CapturePath"]
        XCTAssertEqual(path.buttons.allElementsBoundByIndex.map(\.label), ["1-VIEW", "2-VIEW"])
        XCTAssertTrue(path.buttons["1-VIEW"].isSelected)
        XCTAssertFalse(app.staticTexts["CaptureAwaiting"].exists)

        path.buttons["2-VIEW"].tap()
        XCTAssertTrue(app.staticTexts["CaptureAwaiting"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["CaptureAwaiting"].label, "2-VIEW · NADIR")

        app.terminate()
        app = try launch(resettingDefaults: false)
        XCTAssertTrue(app.segmentedControls["CapturePath"].buttons["2-VIEW"].isSelected)
        XCTAssertEqual(app.staticTexts["CaptureAwaiting"].label, "2-VIEW · NADIR")
    }

    // MARK: Telemetry, the level and the torch (1.2 to 1.4)

    @MainActor
    func testTheTelemetryLineShowsTiltAndDistanceAndTheLevelIsOnTargetWithin5Degrees() throws {
        var app = try launch()
        let telemetry = app.staticTexts["CaptureTelemetry"]
        // The food is seen once the live segmenter has run, and the distance is then to it.
        expect(telemetry, toRead: "tilt 0.0° · dist 33 cm")
        XCTAssertEqual(app.descendants(matching: .any)["CaptureLevel"].value as? String, "on target")
        XCTAssertFalse(app.staticTexts["CaptureStatus"].exists, "nothing to say with tracking established")
        XCTAssertEqual(app.descendants(matching: .any)["CaptureTorch"].label, "Torch")
        attachScreenshot(of: app, named: "Capture")

        app.terminate()
        app = try launch("tilted")
        expect(app.staticTexts["CaptureTelemetry"], toMatch: #"^tilt 10\.0° · dist \d+ cm$"#)
        XCTAssertEqual(app.descendants(matching: .any)["CaptureLevel"].value as? String, "off target")
    }

    // MARK: The shutter (2.2, 2.3, 2.5, 2.6)

    @MainActor
    func testAShutterTapShowsEstimatingWithEveryControlButCloseHiddenThenTheReview() throws {
        let app = try launch("slow")
        let shutter = enabledShutter(in: app)
        // A double tap takes one photo: the second meets the estimating state.
        shutter.doubleTap()

        XCTAssertTrue(app.staticTexts["CaptureEstimating"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["CaptureEstimating"].label, "Estimating")
        XCTAssertTrue(["Finding food", "Measuring", "Working out"].contains(app.staticTexts["CaptureStep"].label))
        for control in ["CaptureShutter", "CapturePath", "CaptureTorch", "CaptureTelemetry", "CaptureLevel"] {
            XCTAssertFalse(app.descendants(matching: .any)[control].exists, "\(control) is hidden")
        }
        XCTAssertTrue(app.buttons["CaptureClose"].isHittable)
        attachScreenshot(of: app, named: "Estimating")

        // The review opens with no further interaction.
        XCTAssertTrue(app.descendants(matching: .any)["MealReviewPage"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["CaptureEstimating"].exists)
    }

    @MainActor
    func testABlockedTapShowsItsChipFor1Point5SecondsAndChangesNothingElse() throws {
        let app = try launch("close")
        let shutter = app.buttons["CaptureShutter"]
        expect(app.staticTexts["CaptureTelemetry"], toMatch: #"^tilt 0\.0° · dist 1\d cm$"#)
        XCTAssertEqual(shutter.value as? String, "disabled")

        shutter.tap()
        let chip = app.staticTexts["CaptureStatus"]
        XCTAssertTrue(chip.waitForExistence(timeout: 2))
        XCTAssertEqual(chip.label, "too close")
        XCTAssertTrue(chip.waitForNonExistence(timeout: 4), "the chip goes after 1.5 seconds")
        XCTAssertTrue(shutter.exists)
        XCTAssertFalse(app.staticTexts["CaptureEstimating"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["RefusalOverlay"].exists)
    }

    @MainActor
    func testClosingDuringAnEstimateLeavesTheLiveCameraAtTheNextOpening() throws {
        let app = try launch("slow")
        enabledShutter(in: app).tap()
        XCTAssertTrue(app.staticTexts["CaptureEstimating"].waitForExistence(timeout: 5))

        app.buttons["CaptureClose"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["CapturePage"].waitForNonExistence(timeout: 5))
        app.tabBars.buttons["Capture"].tap()
        XCTAssertTrue(app.buttons["CaptureShutter"].waitForExistence(timeout: 5))
        // Long enough for the abandoned estimate to have ended: its result shows nowhere.
        XCTAssertFalse(app.descendants(matching: .any)["MealReviewPage"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["CaptureEstimating"].exists)
        XCTAssertTrue(app.buttons["CaptureShutter"].exists)
    }

    // MARK: The photo pair of 2-view (1.2, 2.4, 4.16, 8.3)

    @MainActor
    func testA2ViewCaptureNamesEachPhotoKeepsTheTorchAndRecordsThePairWithTheCardsCorners() throws {
        // The fixed frame looks straight down for both photos, so the oblique tilt is unlocked (13.9).
        let app = try launch("card", arguments: ["-developerMode", "YES", "-obliqueTiltUnlocked", "YES"])
        app.segmentedControls["CapturePath"].buttons["2-VIEW"].tap()
        XCTAssertEqual(app.staticTexts["CaptureAwaiting"].label, "2-VIEW · NADIR")
        XCTAssertFalse(app.descendants(matching: .any)["CaptureNadir"].exists)
        let torch = app.descendants(matching: .any)["CaptureTorch"]
        let off = torch.value as? String
        torch.tap()
        let on = torch.value as? String
        XCTAssertNotEqual(on, off)

        enabledShutter(in: app).tap()
        expect(app.staticTexts["CaptureAwaiting"], toRead: "2-VIEW · OBLIQUE")
        XCTAssertTrue(app.descendants(matching: .any)["CaptureNadir"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any)["CaptureNadir"].label, "Nadir")
        XCTAssertEqual(torch.value as? String, on, "the torch stays as set after the first photo")
        attachScreenshot(of: app, named: "Oblique")

        enabledShutter(in: app).tap()
        XCTAssertTrue(app.descendants(matching: .any)["MealReviewPage"].waitForExistence(timeout: 30))
        app.buttons["MealRecord"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["CapturePage"].waitForNonExistence(timeout: 10))

        // The meal's files: both photos, both masks and the card's four top-down corners.
        let meals = URL(fileURLWithPath: directory).appendingPathComponent("meals")
        let meal = try XCTUnwrap(try FileManager.default.contentsOfDirectory(atPath: meals.path).first)
        let files = try FileManager.default.contentsOfDirectory(atPath: meals.appendingPathComponent(meal).path)
        for name in ["top.heic", "top.mask.png", "oblique.heic", "oblique.mask.png", "card.json"] {
            XCTAssertTrue(files.contains(name), "\(name) is not among \(files)")
        }
        let card = try Data(contentsOf: meals.appendingPathComponent(meal).appendingPathComponent("card.json"))
        let corners = try XCTUnwrap(try JSONSerialization.jsonObject(with: card) as? [[String: Double]])
        XCTAssertEqual(corners.count, 4)
        XCTAssertTrue(corners.allSatisfy { $0["x"] != nil && $0["y"] != nil })
    }

    @MainActor
    func testWithNoDepthSensorThe2ViewShutterAsksForACard() throws {
        let app = try launch("no-depth")
        app.segmentedControls["CapturePath"].buttons["2-VIEW"].tap()
        expect(app.staticTexts["CaptureTelemetry"], toMatch: #"^tilt 0\.0° · dist 3\d cm$"#)
        let shutter = app.buttons["CaptureShutter"]
        // Food is seen within a second or two; the card never is.
        sleep(3)
        XCTAssertEqual(shutter.value as? String, "disabled")
        shutter.tap()
        let chip = app.staticTexts["CaptureStatus"]
        XCTAssertTrue(chip.waitForExistence(timeout: 2))
        XCTAssertEqual(chip.label, "No card in view")

        // In 1-view the same phone asks for none.
        app.segmentedControls["CapturePath"].buttons["1-VIEW"].tap()
        _ = enabledShutter(in: app)
    }

    // MARK: Refusals (7.2, 7.3)

    @MainActor
    func testEachRefusalOfTheEstimateShowsItsChipAndHint() throws {
        let refusals = [
            ("refuse-noSurface", "no surface", "Use a flat surface"), ("refuse-unevenSurface", "uneven surface", "Use a flat surface"),
            ("refuse-noScale", "no scale", "Use two-view mode"), ("refuse-noCard", "no card", "Lay a card by the plate"),
            ("refuse-noVolume", "no volume", "Retake the photo"),
            // A thrown failure shows `error` with its kind, or says that none was given.
            ("fail-memory", "error", "out of memory"), ("fail", "error", "no reason given"),
        ]
        for (option, chip, hint) in refusals {
            let app = try launch(option)
            enabledShutter(in: app).tap()
            XCTAssertTrue(app.descendants(matching: .any)["RefusalOverlay"].waitForExistence(timeout: 20), option)
            XCTAssertEqual(app.descendants(matching: .any)["RefusalChip"].label, chip, option)
            XCTAssertEqual(app.descendants(matching: .any)["RefusalHint"].label, hint, option)
            XCTAssertEqual(
                ["RefusalRetry", "RefusalTwoView", "RefusalCancel"].map { app.buttons[$0].label }, ["Retry", "2-view", "Cancel"], option
            )
            XCTAssertFalse(app.buttons["CaptureShutter"].exists, option)
            if option == "fail-memory" { attachScreenshot(of: app, named: "Refusal") }
            app.terminate()
        }
    }

    @MainActor
    func testRetryAndCancelReturnToTheLiveCameraAndTwoViewSelects2View() throws {
        let app = try launch("refuse-noScale")
        for action in ["RefusalRetry", "RefusalCancel", "RefusalTwoView"] {
            enabledShutter(in: app).tap()
            XCTAssertTrue(app.buttons[action].waitForExistence(timeout: 20), action)
            app.buttons[action].tap()
            XCTAssertTrue(app.buttons["CaptureShutter"].waitForExistence(timeout: 5), action)
            XCTAssertFalse(app.descendants(matching: .any)["RefusalOverlay"].exists, action)
        }
        XCTAssertTrue(app.segmentedControls["CapturePath"].buttons["2-VIEW"].isSelected)
        XCTAssertEqual(app.staticTexts["CaptureAwaiting"].label, "2-VIEW · NADIR")
    }

    // MARK: The layout (capture.md)

    @MainActor
    func testEveryControlIsInsideTheScreenAndClearOfTheOthersInPortraitAndLandscape() throws {
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        let app = try launch("card", arguments: ["-developerMode", "YES", "-obliqueTiltUnlocked", "YES"])
        app.segmentedControls["CapturePath"].buttons["2-VIEW"].tap()
        enabledShutter(in: app).tap()
        XCTAssertTrue(app.descendants(matching: .any)["CaptureNadir"].waitForExistence(timeout: 5))
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            let turned = Date.now.addingTimeInterval(10)
            while (app.frame.width > app.frame.height) != orientation.isLandscape, Date.now < turned { usleep(200_000) }
            XCTAssertEqual(app.frame.width > app.frame.height, orientation.isLandscape)
            attachScreenshot(of: app, named: orientation.isLandscape ? "Landscape" : "Portrait")

            // Down the middle, from the top.
            let names = ["CaptureClose", "CapturePath", "CaptureAwaiting", "CaptureStatus", "CaptureLevel", "CaptureTelemetry", "CaptureShutter"]
            // The turn is animated, so the frames are read until two readings are alike.
            func read() -> [CGRect] { names.map { app.descendants(matching: .any)[$0].firstMatch.frame } }
            var (frames, before) = (read(), [CGRect]())
            while frames != before, Date.now < turned { (before, frames) = (frames, read()) }
            for (name, frame) in zip(names, frames) {
                XCTAssertTrue(app.frame.contains(frame), "\(name) \(frame) is inside the screen")
            }
            for (upper, lower) in zip(frames.indices, frames.indices.dropFirst()) {
                XCTAssertLessThanOrEqual(frames[upper].maxY, frames[lower].minY, "\(names[upper]) is above \(names[lower])")
            }
            // The home indicator's area is at least 20 pt high.
            XCTAssertLessThanOrEqual(frames[6].maxY, app.frame.maxY - 20, "the shutter is inside the safe area")
            let nadir = app.descendants(matching: .any)["CaptureNadir"].firstMatch.frame
            XCTAssertTrue(app.frame.contains(nadir), "the thumbnail \(nadir) is inside the screen")
            XCTAssertLessThanOrEqual(nadir.maxY, frames[4].minY, "the thumbnail is above the level")
            for (name, frame) in zip(names, frames) {
                XCTAssertFalse(nadir.intersects(frame), "the thumbnail is clear of \(name)")
            }
            XCTAssertTrue(app.buttons["CaptureClose"].isHittable)
        }
    }

    // MARK: Access and load checks (1.7)

    @MainActor
    func testDeniedCameraAccessShowsTheNoticeAndLeavesOnlyCloseUsable() throws {
        let app = try launch("denied")
        XCTAssertTrue(app.staticTexts["Camera access denied"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Open Settings"].exists)
        XCTAssertFalse(app.buttons["CaptureShutter"].isEnabled)
        XCTAssertFalse(app.segmentedControls["CapturePath"].isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["CaptureTorch"].isEnabled)
        attachScreenshot(of: app, named: "Denied")

        app.buttons["CaptureClose"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["CapturePage"].waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testABuildWithNoModelsShowsTheErrorPairOnOpeningWithTheShutterDisabled() throws {
        let app = try launch("no-models", needsModels: false)
        XCTAssertEqual(app.descendants(matching: .any)["RefusalChip"].label, "error")
        XCTAssertEqual(app.descendants(matching: .any)["RefusalHint"].label, "no models")
        XCTAssertEqual(app.buttons["CaptureShutter"].value as? String, "disabled")
        app.buttons["CaptureShutter"].tap()
        XCTAssertFalse(app.staticTexts["CaptureEstimating"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["CaptureClose"].isHittable)
    }

    // MARK: Support

    /// Launches with the capture page open. A build without the stub models cannot take a photo,
    /// so a test that needs them is skipped there: `make test-ui` builds with `MODEL_STUB`.
    @MainActor
    private func launch(
        _ options: String = "1", arguments: [String] = [], resettingDefaults: Bool = true, needsModels: Bool = true
    ) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_CAPTURE"] = options
        if resettingDefaults { app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1" }
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Capture"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["CapturePage"].waitForExistence(timeout: 5))
        if needsModels, app.descendants(matching: .any)["RefusalHint"].waitForExistence(timeout: 1) {
            throw XCTSkip("this build has no stub models; run the UI tests with make test-ui")
        }
        return app
    }

    /// The shutter, once every condition holds: tracking is established and food has been seen.
    @MainActor
    private func enabledShutter(in app: XCUIApplication) -> XCUIElement {
        let shutter = app.buttons["CaptureShutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        let enabled = expectation(for: NSPredicate(format: "value == 'enabled'"), evaluatedWith: shutter)
        wait(for: [enabled], timeout: 10)
        return shutter
    }

    @MainActor
    private func expect(_ element: XCUIElement, toRead text: String) {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        let reads = expectation(for: NSPredicate(format: "label == %@", text), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [reads], timeout: 10), .completed, "\(element.label) is not \(text)")
    }

    @MainActor
    private func expect(_ element: XCUIElement, toMatch pattern: String) {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        let matches = expectation(for: NSPredicate(format: "label MATCHES %@", pattern), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [matches], timeout: 10), .completed, "\(element.label) does not match \(pattern)")
    }

    @MainActor
    private func attachScreenshot(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
