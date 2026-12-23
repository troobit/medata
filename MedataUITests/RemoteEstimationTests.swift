import XCTest

/// Remote estimation on the stub build with a scripted model in place of the providers (estimation
/// 10.13, 12.1, 12.4, 12.7, 12.8, 12.10, 12.11, 13.2–13.8, 13.10). `MEDATA_REMOTE` scripts the
/// model's replies and keeps keys in memory; each send is counted in `remote-sends` in the test's
/// data directory. `MEDATA_ESTIMATE_ORDER` gives the estimate order in place of the build's.
final class RemoteEstimationTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"

    /// The stub meal is white rice, numbered 1.
    private static let answer = #"{"foods":[{"number":1,"name":"Basmati rice","closest":"white_rice","grams":150,"carbohydrate":42}]}"#
    /// The default order with the model's `whole` entry above every method.
    private static let remoteFirst = """
        {"version":"test","paths":{"oneView":{"entries":[{"remote":"claude-sonnet-5-5","way":"whole"},{"method":"depth"},\
        {"method":"fused"},{"method":"scaled"},{"method":"card"},{"method":"stereo"},{"method":"own"}]}}}
        """

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    // MARK: The answer on the review (12.4, 12.7, 12.11)

    @MainActor
    func testAnAnswerPlacedAboveTheChosenMethodIsAppliedWithTheTagAndOpeningTheMealSendsNothing() throws {
        let app = launch(replies: [Self.reply(wait: 2)], order: Self.remoteFirst)
        app.openCapture()
        app.buttons["CaptureShutter"].tap()
        let step = app.staticTexts["CaptureStep"]
        XCTAssertTrue(step.waitForExistence(timeout: 10))
        XCTAssertTrue(step.waitForLabel("sonnet5.5", timeout: 10), "the estimating state names the tag while it waits")
        XCTAssertTrue(app.mealReview.waitForExistence(timeout: 30))

        XCTAssertEqual(app.buttons["FoodName.1"].label, "1 Basmati rice sonnet5.5")
        app.buttons["MealMenu"].tap()
        XCTAssertTrue(app.buttons["Retake"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["UseRemote"].exists, "nothing is held")
        app.closeMenu()

        app.recordMeal()
        let database = try AppDatabase(directory: directory)
        XCTAssertEqual(try database.texts("SELECT applied || ' ' || way || ' ' || outcome FROM meal_remote"), ["order whole answered"])
        XCTAssertEqual(sends(), 1)

        app.openMealDetail()
        XCTAssertEqual(app.buttons["FoodName.1"].label, "1 Basmati rice sonnet5.5")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(sends(), 1, "showing a recorded meal sends nothing")
    }

    @MainActor
    func testOtherwiseTheReviewShowsTheOnDeviceEstimateAndUseAppliesTheAnswer() throws {
        let app = launch(replies: [Self.reply()])
        app.openCapture()
        app.takeMeal()
        XCTAssertEqual(app.buttons["FoodName.1"].label, "1 White rice")

        app.chooseFromMealMenu("UseRemote")
        XCTAssertTrue(app.buttons["FoodName.1"].waitForLabel("1 Basmati rice sonnet5.5"))
        app.buttons["MealMenu"].tap()
        XCTAssertTrue(app.buttons["Retake"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["UseRemote"].exists, "the answer is no longer held")
        app.closeMenu()

        app.recordMeal()
        let database = try AppDatabase(directory: directory)
        XCTAssertEqual(try database.texts("SELECT applied || ' ' || way FROM meal_remote"), ["user whole"])
    }

    @MainActor
    func testAFailureAnInvalidAnswerAndATimeoutEachShowTheOnDeviceEstimateWithNoError() throws {
        let replies = [
            #"{"outcome":"network_error"}"#, #"{"outcome":"answered","body":"I think it is rice."}"#, Self.reply(wait: 30),
        ]
        let app = launch(replies: replies, arguments: ["-remoteEstimation.timeout", "5"])
        app.openCapture()
        for attempt in 1...3 {
            let start = Date()
            app.takeMeal()
            XCTAssertEqual(app.buttons["FoodName.1"].label, "1 White rice", "attempt \(attempt)")
            XCTAssertFalse(app.meal("RefusalChip").exists)
            app.buttons["MealMenu"].tap()
            XCTAssertTrue(app.buttons["Retake"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["UseRemote"].exists, "attempt \(attempt) holds nothing")
            if attempt == 3 {
                XCTAssertLessThan(Date().timeIntervalSince(start), 20, "the review does not wait for the answer past the timeout")
            }
            app.buttons["Retake"].tap()
            XCTAssertTrue(app.buttons["CaptureShutter"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["CaptureShutter"].waitForValue("ready"))
        }
        XCTAssertEqual(sends(), 3, "one request a capture, none repeated")
    }

    // MARK: After a refusal (12.8)

    @MainActor
    func testAValidAnswerAfterAnAllowedRefusalOpensTheReviewMadeWithoutMeasurementsAndAnyOtherLeavesTheRefusal() throws {
        let app = launch(replies: [Self.reply(), #"{"outcome":"network_error"}"#], estimate: "partial=noScale,partial=noScale")
        app.openCapture()
        app.takeMeal()
        XCTAssertTrue(app.meal("Signal.madeWithoutMeasurements").waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["FoodName.1"].label, "1 Basmati rice sonnet5.5")
        app.buttons["MealMenu"].tap()
        XCTAssertTrue(app.buttons["Retake"].waitForExistence(timeout: 5))
        app.buttons["Retake"].tap()

        XCTAssertTrue(app.buttons["CaptureShutter"].waitForValue("ready"))
        app.buttons["CaptureShutter"].tap()
        XCTAssertTrue(app.meal("RefusalChip").waitForExistence(timeout: 30), "the refusal stands")
        XCTAssertFalse(app.mealReview.exists)
        XCTAssertEqual(sends(), 2)
    }

    // MARK: The screen (13.2–13.8, 13.10)

    @MainActor
    func testTheScreenOffersTheModelTheKeysAndTheTimeoutWhileTheSwitchIsOn() {
        let app = launch(replies: [], keys: [], switchedOn: false)
        openRemoteSettings(in: app)
        let toggle = app.switches["RemoteEstimationSwitch"]
        XCTAssertEqual(toggle.value as? String, "0", "off by default")
        XCTAssertFalse(app.buttons["RemoteModel"].exists)
        XCTAssertFalse(app.secureTextFields["RemoteKey.anthropic"].exists)

        toggle.switches.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["RemoteKeyNeeded"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["RemoteKeyNeeded"].label, "A key is needed")
        XCTAssertTrue(app.buttons["RemoteModel"].label.contains("Claude Sonnet 5.5"), "the default entry")
        XCTAssertTrue(app.secureTextFields["RemoteKey.anthropic"].exists && app.secureTextFields["RemoteKey.openai"].exists)

        let field = app.secureTextFields["RemoteKey.anthropic"]
        field.tap()
        field.typeText("test-key\n")
        XCTAssertTrue(app.staticTexts["RemoteKeyNeeded"].waitForNonExistence(timeout: 5), "the key is stored")

        XCTAssertTrue(shows("15 s", in: app).exists, "15 seconds by default")
        app.buttons["RemoteTimeout-Increment"].tap()
        XCTAssertTrue(shows("20 s", in: app).waitForExistence(timeout: 5))
        for _ in 0..<5 { app.buttons["RemoteTimeout-Decrement"].tap() }
        XCTAssertTrue(shows("5 s", in: app).waitForExistence(timeout: 5), "it stops at 5")

        app.navigationBars.buttons.firstMatch.tap()
        let row = app.collectionViews["SettingsPage"].buttons["SettingsRow.remoteEstimation"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Claude Sonnet 5.5"), "the row names the selected model: \(row.label)")
        app.collectionViews["SettingsPage"].buttons["SettingsRow.about"].tap()
        XCTAssertTrue(app.collectionViews["AboutPage"].waitForExistence(timeout: 5))
        app.collectionViews["AboutPage"].swipeUp()
        XCTAssertTrue(app.staticTexts["Meal photos are sent to Anthropic (sonnet5.5) when estimating."].exists)
    }

    @MainActor
    func testARefusalsReasonShowsUntilALaterRequestIsAnswered() {
        let app = launch(replies: [#"{"outcome":"refused","reason":"Your credit balance is too low"}"#, Self.reply()])
        app.openCapture()
        app.takeMeal()
        app.buttons["MealMenu"].tap()
        XCTAssertTrue(app.buttons["Discard"].waitForExistence(timeout: 5))
        app.buttons["Discard"].tap()
        openRemoteSettings(in: app)
        XCTAssertTrue(app.staticTexts["RemoteLastRefusal"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["RemoteLastRefusal"].label, "Your credit balance is too low")

        app.openCapture()
        app.takeMeal()
        app.buttons["MealMenu"].tap()
        XCTAssertTrue(app.buttons["Discard"].waitForExistence(timeout: 5))
        app.buttons["Discard"].tap()
        openRemoteSettings(in: app)
        XCTAssertTrue(app.switches["RemoteEstimationSwitch"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["RemoteLastRefusal"].exists)
    }

    @MainActor
    func testTurningTheSwitchOffSendsNothingFromTheNextCaptureAndLeavesRecordedTags() {
        let app = launch(replies: [Self.reply(), Self.reply()], order: Self.remoteFirst, switchedOn: false)
        openRemoteSettings(in: app)
        app.switches["RemoteEstimationSwitch"].switches.firstMatch.tap()
        XCTAssertTrue(app.buttons["RemoteModel"].waitForExistence(timeout: 5))
        app.openCapture()
        app.takeMeal()
        XCTAssertEqual(app.buttons["FoodName.1"].label, "1 Basmati rice sonnet5.5")
        app.recordMeal()

        openRemoteSettings(in: app)
        app.switches["RemoteEstimationSwitch"].switches.firstMatch.tap()
        XCTAssertTrue(app.buttons["RemoteModel"].waitForNonExistence(timeout: 5))
        app.openCapture()
        app.takeMeal()
        XCTAssertEqual(app.buttons["FoodName.1"].label, "1 White rice")
        XCTAssertEqual(sends(), 1, "nothing is sent with the switch off")
        app.buttons["MealMenu"].tap()
        XCTAssertTrue(app.buttons["Discard"].waitForExistence(timeout: 5))
        app.buttons["Discard"].tap()

        app.openMealDetail()
        XCTAssertEqual(app.buttons["FoodName.1"].label, "1 Basmati rice sonnet5.5", "the recorded tag stays")
    }

    // MARK: Support

    /// An answered reply with the stub meal's answer.
    private static func reply(wait: Double? = nil) -> String {
        let body = String(decoding: try! JSONEncoder().encode(answer), as: UTF8.self)
        return #"{"outcome":"answered","body":\#(body)\#(wait.map { #","wait":\#($0)"# } ?? "")}"#
    }

    /// A first launch in the test's data directory with the scripted model and its keys, the switch
    /// on unless `switchedOn` is false, and `order` in place of the build's.
    @MainActor
    private func launch(
        replies: [String], keys: [String] = ["anthropic"], order: String? = nil, estimate: String? = nil, switchedOn: Bool = true,
        arguments: [String] = []
    ) -> XCUIApplication {
        let keyList = keys.map { "\"\($0)\"" }.joined(separator: ",")
        var environment = ["MEDATA_REMOTE": #"{"keys":[\#(keyList)],"wait":0.5,"replies":[\#(replies.joined(separator: ","))]}"#]
        environment["MEDATA_ESTIMATE_ORDER"] = order
        environment["MEDATA_ESTIMATE"] = estimate
        let app = XCUIApplication()
        app.launchArguments = (switchedOn ? ["-remoteEstimation.on", "YES"] : []) + arguments
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        for (key, value) in environment {
            app.launchEnvironment[key] = value
        }
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        return app
    }

    /// Opens the screen from Settings, where the Settings tab does not show it already.
    @MainActor
    private func openRemoteSettings(in app: XCUIApplication) {
        app.tabBars.buttons["Settings"].tap()
        let page = app.collectionViews["RemoteEstimationSettingsPage"]
        guard !page.waitForExistence(timeout: 2) else { return }
        let row = app.collectionViews["SettingsPage"].buttons["SettingsRow.remoteEstimation"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 5))
    }

    /// An element whose label holds `text` exactly, or ends a combined label with it.
    @MainActor
    private func shows(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR label ENDSWITH %@", text, ", \(text)")).firstMatch
    }

    /// The requests the scripted model has been sent.
    private func sends() -> Int {
        let text = (try? String(contentsOfFile: "\(directory)/remote-sends", encoding: .utf8)) ?? ""
        return text.split(separator: "\n").count
    }
}

private extension XCUIElement {
    /// Waits for the label to read `label`.
    @MainActor
    func waitForLabel(_ label: String, timeout: TimeInterval = 10) -> Bool {
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: self)
        return XCTWaiter().wait(for: [shown], timeout: timeout) == .completed
    }
}
