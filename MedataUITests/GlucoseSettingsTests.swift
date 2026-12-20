import XCTest

/// Glucose settings, the LibreLinkUp sign-in sheet and the sensor pairing sheet (glucose 2.3, 3.2,
/// 4.4, 4.5, 5.1, 5.2, 5.8, 6.1, 6.6, 8.2, 9.2, 12.1–12.4). Each test has a data directory of its
/// own and starts as a first launch. A Debug build given `MEDATA_FAKE_SOURCES` builds the three
/// sources over fakes (`Medata/App/DebugSources.swift`):
///
/// - Apple Health finds no sample at its first read; its observer fires 3 seconds after it starts
///   and the read then finds one sample from the writer `Meter`.
/// - LibreLinkUp's account follows no one for an email starting `noone`, two people for
///   `several`, and one person otherwise; for `broken` its readings do not decode.
/// - The sensor search finds `ABBOTT Fake 1` and then `ABBOTT Fake 2`, a second apart. A paired
///   sensor connects after a second and gives one reading timed 2 minutes 50 seconds earlier.
///
/// `MEDATA_SEED=disputed` stores three readings, two of them marked disputed.
final class GlucoseSettingsTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"
    /// The sections of 12.1, top to bottom.
    private let sections = ["connection", "appleHealth", "libreLinkUp", "sensor", "writers", "holdWindow", "target", "disputed"]

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    // MARK: The page (12.1, 12.4)

    @MainActor
    func testThePageHoldsItsSectionsAndNoOtherCopy() {
        let app = launch()
        connectAppleHealth(in: app)
        XCTAssertTrue(element("GlucoseWriter.com.example.meter", in: app).exists)

        var found: [String] = []
        var copy: Set<String> = []
        let form = app.collectionViews["GlucoseSettingsPage"]
        scrollToTop(form)
        for _ in 0..<8 {
            let headers = form.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'GlucoseSection.'")).allElementsBoundByIndex
            for header in headers.sorted(by: { $0.frame.minY < $1.frame.minY }) {
                let name = String(header.identifier.dropFirst("GlucoseSection.".count))
                if !found.contains(name) { found.append(name) }
            }
            copy.formUnion(form.staticTexts.allElementsBoundByIndex.map(\.label))
            copy.formUnion(form.buttons.allElementsBoundByIndex.map(\.label))
            form.swipeUp()
        }
        XCTAssertEqual(found, sections)

        // Every line is a section's title, a state, a time, a control or a value: no medical,
        // privacy or reassurance copy (12.4). A labelled row shows as its label, its value and
        // both together.
        let time = "[0-9]+ [A-Z][a-z]+ [0-9]{4}, [0-9]{2}:[0-9]{2}"
        let allowed = [
            "cgm connection", "Apple Health", "LibreLinkUp", "Sensor", "Apple Health writers", "Hold window", "Target range",
            "Disputed readings", "Not connected", "Not selected", "Not paired", "Working", "Connect", "Disconnect", "Pair",
            "Last reading", time, "Last reading, \(time)", "Meter", "cgm", "bgl", "Meter, cgm", "15 min", "Lower", "Upper",
            "3\\.9 mmol/L", "10\\.0 mmol/L", "Lower, 3\\.9 mmol/L", "Upper, 10\\.0 mmol/L", "0",
            ".*Increment", ".*Decrement",
        ]
        let unexpected = copy.filter { line in
            !line.isEmpty && !allowed.contains { line.range(of: "^\($0)$", options: .regularExpression) != nil }
        }
        XCTAssertTrue(unexpected.isEmpty, "unexpected copy: \(unexpected.sorted())")
    }

    @MainActor
    func testTheHoldWindowAndTheTargetKeepToTheirBoundsAndTheDisputedCountFollowsTheDatabase() {
        let app = launch(seed: "disputed")
        XCTAssertEqual(element("GlucoseDisputed", in: app).label, "2")

        let hold = element("GlucoseHoldWindow", in: app)
        XCTAssertEqual(hold.label, "15 min")
        step(app.buttons["GlucoseHoldWindow-Increment"], until: "30 min", on: hold, steps: ["20 min", "25 min", "30 min"])
        step(app.buttons["GlucoseHoldWindow-Decrement"], until: "5 min", on: hold, steps: ["25 min", "20 min", "15 min", "10 min", "5 min"])

        let lower = element("GlucoseTargetLower", in: app)
        XCTAssertEqual(lower.label, "Lower, 3.9 mmol/L")
        holdDown(app.buttons["GlucoseTargetLower-Decrement"], until: "Lower, 3.0 mmol/L", on: lower)
        holdDown(app.buttons["GlucoseTargetLower-Increment"], until: "Lower, 6.0 mmol/L", on: lower)

        let upper = element("GlucoseTargetUpper", in: app)
        XCTAssertEqual(upper.label, "Upper, 10.0 mmol/L")
        app.buttons["GlucoseTargetUpper-Decrement"].tap()
        XCTAssertTrue(waitFor(upper, label: "Upper, 9.9 mmol/L"), "steps of 0.1")
        holdDown(app.buttons["GlucoseTargetUpper-Increment"], until: "Upper, 15.0 mmol/L", on: upper)
        holdDown(app.buttons["GlucoseTargetUpper-Decrement"], until: "Upper, 6.1 mmol/L", on: upper)
    }

    /// A changed target range recolours Home's value with no further action (9.2): 7.0 is in
    /// range until the upper bound falls below it.
    @MainActor
    func testANewTargetRangeRecoloursHomesValue() {
        let app = launch(seed: "home")
        let upper = element("GlucoseTargetUpper", in: app)
        holdDown(app.buttons["GlucoseTargetUpper-Decrement"], until: "Upper, 6.1 mmol/L", on: upper)
        app.tabBars.buttons["Home"].tap()
        let glucose = app.buttons["HomeGlucose"]
        XCTAssertTrue(glucose.waitForExistence(timeout: 5))
        let hues = glucose.statusHues()
        XCTAssertGreaterThan(hues[.amber] ?? 0, 50, "7.0 is above 6.1, so amber: \(hues)")
        XCTAssertNil(hues[.green])
    }

    // MARK: Sources (3.2, 4.4, 4.5, 5.8, 6.6, 12.2, 12.3)

    /// Apple Health's state changes as its fake reads, with no touch (12.3).
    @MainActor
    func testAppleHealthShowsNoReadingsReceivedThenWorkingWithNoTouch() {
        let app = launch()
        let action = element("GlucoseAction.appleHealth", in: app)
        XCTAssertEqual(action.label, "Connect")
        XCTAssertEqual(element("GlucoseState.appleHealth", in: app).label, "Not connected")
        action.tap()
        XCTAssertTrue(app.staticTexts["No readings received"].waitForExistence(timeout: 5), "connected, no sample yet (4.4)")
        XCTAssertTrue(waitFor(element("GlucoseState.appleHealth", in: app), label: "Working", timeout: 10), "the observer's read, untouched")
        XCTAssertTrue(element("GlucoseLastReading.appleHealth", in: app).label.hasPrefix("Last reading, "))
        XCTAssertEqual(element("GlucoseAction.appleHealth", in: app).label, "Disconnect")

        element("GlucoseAction.appleHealth", in: app).tap()
        XCTAssertTrue(waitFor(element("GlucoseState.appleHealth", in: app), label: "Not connected"))
    }

    @MainActor
    func testAWritersSettingCanBeSetAndPersists() {
        var app = launch()
        connectAppleHealth(in: app)
        let writer = element("GlucoseWriter.com.example.meter", in: app)
        XCTAssertEqual(writer.label, "Meter, cgm", "a writer first seen is cgm")
        writer.tap()
        app.buttons["bgl"].firstMatch.tap()
        XCTAssertTrue(waitFor(element("GlucoseWriter.com.example.meter", in: app), label: "Meter, bgl"))

        app.terminate()
        app = launch(firstLaunch: false)
        XCTAssertEqual(element("GlucoseWriter.com.example.meter", in: app).label, "Meter, bgl")
    }

    @MainActor
    func testTheSignInSheetSaysWhoTheAccountFollowsAndClosesOnSuccess() {
        let app = launch()
        XCTAssertEqual(element("GlucoseState.libreLinkUp", in: app).label, "Not connected")
        let connect = element("GlucoseAction.libreLinkUp", in: app)
        XCTAssertEqual(connect.label, "Connect")
        connect.tap()
        XCTAssertTrue(app.collectionViews["LibreLinkUpSignInPage"].waitForExistence(timeout: 5))

        signIn("noone@example.com", in: app)
        XCTAssertTrue(waitFor(app.staticTexts["LibreLinkUpFailure"], label: "Account follows no one"))
        XCTAssertTrue(app.collectionViews["LibreLinkUpSignInPage"].exists, "the sheet stays open")

        signIn("several@example.com", in: app)
        XCTAssertTrue(waitFor(app.staticTexts["LibreLinkUpFailure"], label: "Account follows more than one person"))
        XCTAssertTrue(app.collectionViews["LibreLinkUpSignInPage"].exists)

        signIn("one@example.com", in: app)
        XCTAssertTrue(app.collectionViews["LibreLinkUpSignInPage"].waitForNonExistence(timeout: 10), "the sheet closes")
        dismissSavePassword(in: app)
        XCTAssertTrue(waitFor(element("GlucoseState.libreLinkUp", in: app), label: "Working"))
        XCTAssertTrue(element("GlucoseLastFetch.libreLinkUp", in: app).label.hasPrefix("Last successful fetch, "), "12.2")
        XCTAssertTrue(element("GlucoseLastReading.libreLinkUp", in: app).label.hasPrefix("Last reading, "))
        XCTAssertEqual(element("GlucoseAction.libreLinkUp", in: app).label, "Disconnect")
    }

    @MainActor
    func testANotWorkingSourceShowsItsReason() {
        let app = launch()
        element("GlucoseAction.libreLinkUp", in: app).tap()
        XCTAssertTrue(app.collectionViews["LibreLinkUpSignInPage"].waitForExistence(timeout: 5))
        signIn("broken@example.com", in: app)
        XCTAssertTrue(app.collectionViews["LibreLinkUpSignInPage"].waitForNonExistence(timeout: 10))
        dismissSavePassword(in: app)
        XCTAssertTrue(waitFor(element("GlucoseState.libreLinkUp", in: app), label: "Not working, Data not recognised"))
    }

    /// Selecting the sensor shows LibreLinkUp as not selected (5.8); a paired sensor goes from
    /// `Searching` to `Connected`, and to `No signal` once its reading is 3 minutes old, with no
    /// event and no touch (6.6, 12.3).
    @MainActor
    func testTheSensorPairsConnectsAndLosesItsSignalWithNoTouch() {
        let app = launch()
        signInToLibreLinkUp(in: app)
        let connection = app.segmentedControls["GlucoseConnection"]
        scrollTo(connection, in: app)
        connection.buttons["Sensor"].tap()
        XCTAssertTrue(waitFor(element("GlucoseState.libreLinkUp", in: app), label: "Not selected"))
        XCTAssertEqual(element("GlucoseState.sensor", in: app).label, "Not paired")

        element("GlucoseAction.sensor", in: app).tap()
        let first = app.buttons["ABBOTT Fake 1"]
        let second = app.buttons["ABBOTT Fake 2"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(second.waitForExistence(timeout: 5), "listed as it arrives")
        second.tap()
        XCTAssertTrue(app.collectionViews["SensorPairingPage"].waitForNonExistence(timeout: 5), "confirming closes the sheet")

        let state = element("GlucoseState.sensor", in: app)
        XCTAssertTrue(waitFor(state, label: "Connected", timeout: 10))
        XCTAssertTrue(element("GlucoseLastReading.sensor", in: app).label.hasPrefix("Last reading, "))
        XCTAssertEqual(element("GlucoseAction.sensor", in: app).label, "Disconnect")
        XCTAssertTrue(waitFor(state, label: "No signal", timeout: 40), "the reading is over 3 minutes old")
    }

    @MainActor
    func testClosingThePairingSheetEndsTheSearch() {
        let app = launch()
        let state = element("GlucoseState.sensor", in: app)
        element("GlucoseAction.sensor", in: app).tap()
        XCTAssertTrue(app.buttons["ABBOTT Fake 1"].waitForExistence(timeout: 5))
        // Under the sheet, so read where it is.
        XCTAssertEqual(state.label, "Searching")
        app.buttons["SensorPairingClose"].tap()
        XCTAssertTrue(app.collectionViews["SensorPairingPage"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(waitFor(element("GlucoseState.sensor", in: app), label: "Not paired"), "the search has ended")
    }

    // MARK: Helpers

    /// Launches on Glucose settings, over fake sources.
    @MainActor
    private func launch(seed: String? = nil, firstLaunch: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_FAKE_SOURCES"] = "1"
        app.launchEnvironment["MEDATA_SEED"] = seed
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = firstLaunch ? "1" : nil
        app.launch()
        app.tabBars.buttons["Settings"].tap()
        app.collectionViews["SettingsPage"].buttons["SettingsRow.glucose"].tap()
        XCTAssertTrue(app.collectionViews["GlucoseSettingsPage"].waitForExistence(timeout: 10))
        return app
    }

    /// The element with this identifier, scrolled into view.
    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let element = app.collectionViews["GlucoseSettingsPage"].descendants(matching: .any)[identifier].firstMatch
        scrollTo(element, in: app)
        return element
    }

    /// Scrolls the form until `element` is built and hittable. A `Form` builds only the rows on
    /// screen; each scroll is left to come to rest.
    @MainActor
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        let form = app.collectionViews["GlucoseSettingsPage"]
        if element.exists && element.isHittable { return }
        // The system's offer to save a password can come late and cover the page.
        dismissSavePassword(in: app, waiting: 0)
        scrollToTop(form)
        for _ in 0..<10 {
            if element.exists && element.isHittable { return }
            form.swipeUp(velocity: .slow)
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertTrue(element.exists && element.isHittable, "\(element) is on screen")
    }

    @MainActor
    private func scrollToTop(_ form: XCUIElement) {
        for _ in 0..<6 {
            form.swipeDown(velocity: .fast)
        }
        Thread.sleep(forTimeInterval: 0.5)
    }

    @MainActor
    private func waitFor(_ element: XCUIElement, label: String, timeout: TimeInterval = 5) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Taps once for each expected step, then finds the button disabled at the bound.
    @MainActor
    private func step(_ button: XCUIElement, until bound: String, on stepper: XCUIElement, steps: [String]) {
        for label in steps {
            button.tap()
            XCTAssertTrue(waitFor(stepper, label: label), label)
        }
        XCTAssertEqual(stepper.label, bound)
        XCTAssertFalse(button.isEnabled, "\(bound) is the bound")
        button.tap()
        XCTAssertEqual(stepper.label, bound, "no step past \(bound)")
    }

    /// Holds the button down, as a person does to repeat a step, until the bound; the button is
    /// then disabled and a further tap changes nothing.
    @MainActor
    private func holdDown(_ button: XCUIElement, until bound: String, on stepper: XCUIElement) {
        for _ in 0..<6 where stepper.label != bound {
            button.press(forDuration: 5)
        }
        XCTAssertEqual(stepper.label, bound)
        XCTAssertFalse(button.isEnabled, "\(bound) is the bound")
        button.tap()
        XCTAssertEqual(stepper.label, bound, "no step past \(bound)")
    }

    @MainActor
    private func connectAppleHealth(in app: XCUIApplication) {
        element("GlucoseAction.appleHealth", in: app).tap()
        XCTAssertTrue(waitFor(element("GlucoseState.appleHealth", in: app), label: "Working", timeout: 10))
    }

    @MainActor
    private func signInToLibreLinkUp(in app: XCUIApplication) {
        element("GlucoseAction.libreLinkUp", in: app).tap()
        XCTAssertTrue(app.collectionViews["LibreLinkUpSignInPage"].waitForExistence(timeout: 5))
        signIn("one@example.com", in: app)
        XCTAssertTrue(app.collectionViews["LibreLinkUpSignInPage"].waitForNonExistence(timeout: 10))
        dismissSavePassword(in: app)
        XCTAssertTrue(waitFor(element("GlucoseState.libreLinkUp", in: app), label: "Working"))
    }

    /// Types the email and a password into the sign-in sheet and signs in.
    @MainActor
    private func signIn(_ email: String, in app: XCUIApplication) {
        let field = app.textFields["LibreLinkUpEmail"]
        field.tap()
        if let typed = field.value as? String, !typed.isEmpty, typed != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: typed.count))
        }
        field.typeText(email)
        let password = app.secureTextFields["LibreLinkUpPassword"]
        password.tap()
        if let typed = password.value as? String, !typed.isEmpty, typed != password.placeholderValue {
            password.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: typed.count))
        }
        password.typeText("password")
        app.buttons["LibreLinkUpSignIn"].tap()
    }

    /// The system offers to save the password a few seconds after a sign-in form closes, and takes
    /// every tap while it shows.
    @MainActor
    private func dismissSavePassword(in app: XCUIApplication, waiting: TimeInterval = 4) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for owner in [app, springboard] {
            let notNow = owner.buttons["Not Now"]
            if notNow.waitForExistence(timeout: waiting) {
                notNow.tap()
                Thread.sleep(forTimeInterval: 1)
                return
            }
        }
    }
}
