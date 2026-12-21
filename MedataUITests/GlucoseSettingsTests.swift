import XCTest

/// Glucose settings and its two sheets (glucose 2.3, 3.2, 4.4, 4.5, 5.1, 5.2, 5.8, 6.1, 6.6, 8.2,
/// 9.2, 12.1–12.4). Each test has a data directory of its own and starts as a first launch. A Debug
/// build given `MEDATA_FAKE_SOURCES` reads from fakes in place of Apple Health, LibreLinkUp and
/// Bluetooth (`DebugSources` in the app):
///
/// - Apple Health holds two samples, from writers named `Meter` and `Sensor app`; with the option
///   `health-empty` it holds none.
/// - LibreLinkUp's answer follows the email: `none@…` follows no one, `several@…` follows two
///   people, `rate@…` signs in and is then told its requests are too frequent, and any other
///   signs in and returns one reading.
/// - A pairing search finds `ABBOTT 1` and, a second later, `ABBOTT 2`. A paired sensor connects
///   after two seconds and gives one reading taken 165 seconds before, so it is `Connected` for
///   15 seconds. With the option `bluetooth-denied`, Bluetooth access is refused.
final class GlucoseSettingsTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"
    /// Which way `reveal` last had to scroll the form.
    private var scrolledToEnd = false

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    // MARK: The form (12.1, 12.4)

    @MainActor
    func testTheFormHoldsItsSectionsAndNoOtherCopy() {
        let app = launch()
        var seen: [String] = []
        // The form builds only the rows on screen, so it is read as it scrolls.
        for _ in 0..<3 {
            // A titled row reads as `<title>, <value>`, and a stepper's buttons add their own names.
            let labels = page(in: app).staticTexts.allElementsBoundByIndex.map(\.label) + page(in: app).buttons.allElementsBoundByIndex.map(\.label)
            for text in labels.flatMap({ $0.components(separatedBy: ", ") }) where !seen.contains(text) {
                seen.append(text)
            }
            page(in: app).swipeUp()
        }

        let expected = [
            "cgm connection", "Sensor", "LibreLinkUp",
            "Apple Health", "Not connected", "Last reading", "–", "Connect",
            "Last fetch", "Not paired", "Pair",
            "Apple Health writers",
            "Hold window", "15 min", "Target range", "Lower", "3.9 mmol/L", "Upper", "10.0 mmol/L",
            "Disputed readings", "0",
        ]
        let copy = seen.filter { !["Increment", "Decrement", ""].contains($0) }
        XCTAssertEqual(Set(copy), Set(expected), "extra: \(Set(copy).subtracting(expected)), missing: \(Set(expected).subtracting(copy))")
    }

    @MainActor
    func testEachSourceShowsItsStateItsLastReadingAndOneAction() {
        let app = launch()
        for (source, state, action) in [("appleHealth", "Not connected", "Connect"), ("libreLinkUp", "Not connected", "Connect"), ("sensor", "Not paired", "Pair")] {
            XCTAssertEqual(self.state(source, in: app).label, state, source)
            XCTAssertEqual(lastReading(source, in: app), "–", source)
            XCTAssertEqual(self.action(source, in: app).label, action, source)
        }
        XCTAssertEqual(value(of: "GlucoseLastFetch", in: app), "–")

        action("appleHealth", in: app).tap()

        expect("Working", for: "appleHealth", in: app)
        XCTAssertNotEqual(lastReading("appleHealth", in: app), "–")
        XCTAssertEqual(action("appleHealth", in: app).label, "Disconnect")
        XCTAssertEqual(state("libreLinkUp", in: app).label, "Not connected", "the other sources are as they were")

        action("appleHealth", in: app).tap()

        expect("Not connected", for: "appleHealth", in: app)
        XCTAssertEqual(action("appleHealth", in: app).label, "Connect")
    }

    /// Connected with nothing ever delivered is not shown as working (3.2, 4.4).
    @MainActor
    func testAppleHealthWithNoSamplesSaysNoReadingsReceived() {
        let app = launch(options: "health-empty")

        action("appleHealth", in: app).tap()

        XCTAssertTrue(app.staticTexts["No readings received"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Working"].exists)
        XCTAssertFalse(app.buttons["Open Settings"].exists, "nothing is claimed about access")
        XCTAssertEqual(action("appleHealth", in: app).label, "Disconnect")
    }

    // MARK: Writers (4.5)

    @MainActor
    func testAWritersProvenanceCanBeSetAndPersists() {
        var app = launch()
        action("appleHealth", in: app).tap()
        var meter = writer("fake.meter", in: app)
        XCTAssertTrue(meter.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Meter"].exists && app.staticTexts["Sensor app"].exists, "listed by name")
        XCTAssertTrue(meter.buttons["cgm"].isSelected, "cgm until set")

        meter.buttons["bgl"].tap()
        XCTAssertTrue(meter.buttons["bgl"].isSelected)
        XCTAssertTrue(writer("fake.sensor", in: app).buttons["cgm"].isSelected, "only that writer changes")

        app.terminate()
        app = launch(firstLaunch: false)
        meter = writer("fake.meter", in: app)
        XCTAssertTrue(meter.waitForExistence(timeout: 5))
        XCTAssertTrue(meter.buttons["bgl"].isSelected)
        XCTAssertTrue(writer("fake.sensor", in: app).buttons["cgm"].isSelected)
    }

    // MARK: Hold window, target range, disputed count (8.2, 9.2, 2.3)

    @MainActor
    func testTheHoldWindowStepsByFiveAndTheBoundsByATenth() {
        let app = launch()

        stepper("GlucoseHoldWindow", "Increment", in: app).tap()
        XCTAssertEqual(value(of: "GlucoseHoldWindow", in: app), "20 min")
        stepper("GlucoseHoldWindow", "Decrement", in: app).tap()
        stepper("GlucoseHoldWindow", "Decrement", in: app).tap()
        XCTAssertEqual(value(of: "GlucoseHoldWindow", in: app), "10 min")

        stepper("GlucoseTargetLower", "Increment", in: app).tap()
        XCTAssertEqual(value(of: "GlucoseTargetLower", in: app), "4.0 mmol/L")
        stepper("GlucoseTargetUpper", "Decrement", in: app).tap()
        XCTAssertEqual(value(of: "GlucoseTargetUpper", in: app), "9.9 mmol/L")
    }

    @MainActor
    func testTheHoldWindowAndTheTargetBoundsStopAtTheirLimits() {
        // Hold window 30, lower bound 6.0, upper bound 6.1.
        var app = launch(settings: #"{"holdWindowMinutes":30,"target":{"lower":6.0,"upper":6.1},"cgmConnection":"libreLinkUp"}"#)
        XCTAssertEqual(value(of: "GlucoseHoldWindow", in: app), "30 min")
        XCTAssertFalse(stepper("GlucoseHoldWindow", "Increment", in: app).isEnabled)
        XCTAssertEqual(value(of: "GlucoseTargetLower", in: app), "6.0 mmol/L")
        XCTAssertFalse(stepper("GlucoseTargetLower", "Increment", in: app).isEnabled)
        XCTAssertEqual(value(of: "GlucoseTargetUpper", in: app), "6.1 mmol/L")
        XCTAssertFalse(stepper("GlucoseTargetUpper", "Decrement", in: app).isEnabled)
        app.terminate()

        // Hold window 5, lower bound 3.0, upper bound 15.0.
        app = launch(settings: #"{"holdWindowMinutes":5,"target":{"lower":3.0,"upper":15.0},"cgmConnection":"libreLinkUp"}"#)
        XCTAssertEqual(value(of: "GlucoseHoldWindow", in: app), "5 min")
        XCTAssertFalse(stepper("GlucoseHoldWindow", "Decrement", in: app).isEnabled)
        XCTAssertEqual(value(of: "GlucoseTargetLower", in: app), "3.0 mmol/L")
        XCTAssertFalse(stepper("GlucoseTargetLower", "Decrement", in: app).isEnabled)
        XCTAssertEqual(value(of: "GlucoseTargetUpper", in: app), "15.0 mmol/L")
        XCTAssertFalse(stepper("GlucoseTargetUpper", "Increment", in: app).isEnabled)
    }

    /// The `disputed` seed holds three readings, two of them marked disputed.
    @MainActor
    func testTheDisputedCountFollowsTheDatabase() {
        let app = launch(seed: "disputed")

        XCTAssertEqual(value(of: "GlucoseDisputed", in: app), "2")
    }

    // MARK: LibreLinkUp (5.1, 5.2, 5.8, 12.2, 12.3)

    @MainActor
    func testTheSignInSheetSaysWhichFailureAndClosesOnSuccess() {
        let app = launch()
        action("libreLinkUp", in: app).tap()
        let sheet = app.collectionViews["LibreLinkUpSignInPage"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["SignInConnect"].isEnabled, "nothing to send yet")

        signIn("none@example.com", in: app)
        XCTAssertTrue(app.staticTexts["Account follows no one"].waitForExistence(timeout: 5))
        XCTAssertTrue(sheet.exists, "the sheet stays open")

        signIn("several@example.com", in: app)
        XCTAssertTrue(app.staticTexts["Account follows more than one person"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Account follows no one"].exists)
        XCTAssertTrue(sheet.exists)

        signIn("user@example.com", in: app)
        XCTAssertFalse(sheet.exists, "closes on success")

        // The first fetch follows with no touch (12.3), and its time is shown (12.2).
        expect("Working", for: "libreLinkUp", in: app)
        XCTAssertTrue(wait { self.value(of: "GlucoseLastFetch", in: app) != "–" }, "the last successful fetch")
        XCTAssertNotEqual(lastReading("libreLinkUp", in: app), "–")
        XCTAssertEqual(action("libreLinkUp", in: app).label, "Disconnect")

        action("libreLinkUp", in: app).tap()
        expect("Not connected", for: "libreLinkUp", in: app)
        XCTAssertEqual(value(of: "GlucoseLastFetch", in: app), "–")
    }

    /// A status the source sends appears while the page shows, with no touch (12.3), and a source
    /// that is not working says why (3.2).
    @MainActor
    func testAFailedFetchShowsNotWorkingWithItsReason() {
        let app = launch()
        action("libreLinkUp", in: app).tap()
        XCTAssertTrue(app.collectionViews["LibreLinkUpSignInPage"].waitForExistence(timeout: 5))

        signIn("rate@example.com", in: app)

        expect("Not working", for: "libreLinkUp", in: app)
        XCTAssertEqual(app.staticTexts["GlucoseReason.libreLinkUp"].label, "Too many requests")
        XCTAssertEqual(state("appleHealth", in: app).label, "Not connected")
    }

    @MainActor
    func testTheConnectionNotSelectedSaysSo() {
        let app = launch()
        let picker = app.segmentedControls["GlucoseConnection"]
        XCTAssertTrue(picker.buttons["LibreLinkUp"].isSelected, "LibreLinkUp until set")
        action("libreLinkUp", in: app).tap()
        XCTAssertTrue(app.collectionViews["LibreLinkUpSignInPage"].waitForExistence(timeout: 5))
        signIn("user@example.com", in: app)
        expect("Working", for: "libreLinkUp", in: app)

        reveal(picker, in: app).buttons["Sensor"].tap()

        XCTAssertTrue(picker.buttons["Sensor"].isSelected)
        expect("Not selected", for: "libreLinkUp", in: app)
        XCTAssertEqual(action("libreLinkUp", in: app).label, "Disconnect", "it keeps its sign-in")
        XCTAssertEqual(state("sensor", in: app).label, "Not paired")

        reveal(picker, in: app).buttons["LibreLinkUp"].tap()
        expect("Working", for: "libreLinkUp", in: app)
    }

    // MARK: Sensor (6.1, 6.6, 12.3)

    @MainActor
    func testPairingListsSensorsAsTheyAreFoundAndTheStateFollowsWithNoTouch() {
        let app = launch()
        app.segmentedControls["GlucoseConnection"].buttons["Sensor"].tap()
        action("sensor", in: app).tap()
        let sheet = app.collectionViews["SensorPairingPage"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))

        XCTAssertTrue(sheet.buttons["ABBOTT 1"].waitForExistence(timeout: 5), "by the name it announces")
        XCTAssertTrue(sheet.buttons["ABBOTT 2"].waitForExistence(timeout: 5), "as they arrive")
        sheet.buttons["ABBOTT 2"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "confirming closes the sheet")

        // Nothing is touched from here: the page follows the sensor.
        expect("Connected", for: "sensor", in: app, timeout: 15)
        XCTAssertNotEqual(lastReading("sensor", in: app), "–")
        XCTAssertEqual(action("sensor", in: app).label, "Disconnect")
        // No event follows the one reading; three minutes after it was taken the state changes.
        expect("No signal", for: "sensor", in: app, timeout: 45)

        action("sensor", in: app).tap()
        expect("Not paired", for: "sensor", in: app)
        XCTAssertEqual(action("sensor", in: app).label, "Pair")
    }

    @MainActor
    func testClosingThePairingSheetEndsTheSearch() {
        let app = launch()
        app.segmentedControls["GlucoseConnection"].buttons["Sensor"].tap()
        action("sensor", in: app).tap()
        let sheet = app.collectionViews["SensorPairingPage"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(sheet.buttons["ABBOTT 1"].waitForExistence(timeout: 5))
        expect("Searching", for: "sensor", in: app)

        app.buttons["PairingClose"].tap()

        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        expect("Not paired", for: "sensor", in: app)
    }

    @MainActor
    func testBluetoothAccessDeniedShowsTheNoticeWithOpenSettings() {
        let app = launch(options: "bluetooth-denied")
        app.segmentedControls["GlucoseConnection"].buttons["Sensor"].tap()
        action("sensor", in: app).tap()
        let sheet = app.collectionViews["SensorPairingPage"]
        XCTAssertTrue(sheet.buttons["ABBOTT 1"].waitForExistence(timeout: 5))
        sheet.buttons["ABBOTT 1"].tap()

        XCTAssertTrue(app.staticTexts["Bluetooth access denied"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Open Settings"].exists)
    }

    // MARK: Helpers

    /// Launches with the fake sources and opens Settings › Glucose. `settings` is stored glucose
    /// settings, as JSON, that the launch starts with.
    @MainActor
    private func launch(options: String = "1", seed: String? = nil, settings: String? = nil, firstLaunch: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_FAKE_SOURCES"] = options
        app.launchEnvironment["MEDATA_SEED"] = seed
        app.launchEnvironment["MEDATA_GLUCOSE_SETTINGS"] = settings
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = firstLaunch ? "1" : nil
        app.launch()
        app.tabBars.buttons["Settings"].tap()
        app.collectionViews["SettingsPage"].buttons["SettingsRow.glucose"].tap()
        XCTAssertTrue(page(in: app).waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func page(in app: XCUIApplication) -> XCUIElement {
        app.collectionViews["GlucoseSettingsPage"]
    }

    /// Scrolls the form until `element` is there, and can be tapped if it is a button: the form
    /// builds only the rows on screen. It scrolls on from where it is, then back the other way,
    /// and lets each scroll come to rest.
    @MainActor
    @discardableResult
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) -> XCUIElement {
        let startedAtEnd = scrolledToEnd
        for swipe in 0..<6 {
            if element.exists, element.elementType != .button || element.isHittable { break }
            let up = (swipe < 3) != startedAtEnd
            if up { page(in: app).swipeUp(velocity: .slow) } else { page(in: app).swipeDown(velocity: .slow) }
            scrolledToEnd = up
            Thread.sleep(forTimeInterval: 0.5)
        }
        return element
    }

    @MainActor
    private func state(_ source: String, in app: XCUIApplication) -> XCUIElement {
        reveal(app.staticTexts["GlucoseState.\(source)"], in: app)
    }

    @MainActor
    private func action(_ source: String, in app: XCUIApplication) -> XCUIElement {
        reveal(app.buttons["GlucoseAction.\(source)"], in: app)
    }

    @MainActor
    private func writer(_ bundle: String, in app: XCUIApplication) -> XCUIElement {
        reveal(app.segmentedControls["GlucoseWriter.\(bundle)"], in: app)
    }

    /// One of a stepper's two buttons, `Increment` or `Decrement`.
    @MainActor
    private func stepper(_ identifier: String, _ button: String, in app: XCUIApplication) -> XCUIElement {
        reveal(app.buttons["\(identifier)-\(button)"], in: app)
    }

    /// The value of a titled row, whose label is `<title>, <value>`. A stepper's row is read
    /// from one of its buttons, `<title>, <value>, Increment`.
    @MainActor
    private func value(of identifier: String, in app: XCUIApplication) -> String {
        let isStepper = ["GlucoseHoldWindow", "GlucoseTargetLower", "GlucoseTargetUpper"].contains(identifier)
        let row = isStepper ? app.buttons["\(identifier)-Increment"] : app.descendants(matching: .any)[identifier]
        let parts = reveal(row, in: app).label.components(separatedBy: ", ")
        return parts.count > 1 ? parts[1] : ""
    }

    @MainActor
    private func lastReading(_ source: String, in app: XCUIApplication) -> String {
        value(of: "GlucoseLastReading.\(source)", in: app)
    }

    /// Waits for a source's state to read `line`, touching nothing.
    @MainActor
    private func expect(_ line: String, for source: String, in app: XCUIApplication, timeout: TimeInterval = 10, file: StaticString = #filePath, line number: UInt = #line) {
        let element = app.staticTexts["GlucoseState.\(source)"]
        reveal(element, in: app)
        let reached = wait(timeout: timeout) { element.exists && element.label == line }
        XCTAssertTrue(reached, "\(source) is \(element.exists ? element.label : "not shown"), not \(line)", file: file, line: number)
    }

    @MainActor
    private func wait(timeout: TimeInterval = 10, until condition: () -> Bool) -> Bool {
        let end = Date.now + timeout
        while Date.now < end {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return condition()
    }

    /// Replaces the email, types a password and taps the sheet's action.
    @MainActor
    private func signIn(_ email: String, in app: XCUIApplication) {
        let field = app.textFields["SignInEmail"]
        field.tap()
        let old = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old == "Email" ? 0 : old.count) + email)
        let password = app.secureTextFields["SignInPassword"]
        password.tap()
        password.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "secret")
        app.buttons["SignInConnect"].tap()
        guard !email.hasPrefix("none@"), !email.hasPrefix("several@") else { return }
        // Once the sheet has closed on a sign-in, the system offers to save the password, over the
        // app. A tap that lands while the prompt is still coming in is lost, so `Not Now` is tapped
        // again, once it can be, until the prompt has gone.
        XCTAssertTrue(app.collectionViews["LibreLinkUpSignInPage"].waitForNonExistence(timeout: 5), "closes on success")
        let owners = [XCUIApplication(bundleIdentifier: "com.apple.springboard"), app]
        var end = Date.now + 8
        var shown = false
        while Date.now < end {
            guard let notNow = owners.map({ $0.buttons["Not Now"] }).first(where: { $0.exists }) else {
                if shown { return }
                Thread.sleep(forTimeInterval: 0.25)
                continue
            }
            if !shown {
                shown = true
                end = Date.now + 10
            }
            if notNow.isHittable {
                notNow.tap()
                Thread.sleep(forTimeInterval: 1)
            } else {
                Thread.sleep(forTimeInterval: 0.25)
            }
        }
        XCTAssertFalse(shown, "the Save Password prompt stays open")
    }
}
