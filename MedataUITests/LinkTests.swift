import XCTest

/// Links (platform 6.2, 6.4–6.8, 6.11, 6.12). A cold start uses `XCUIApplication.open`, which
/// relaunches the app with the link; with the app running, the system opens the link, as another
/// app would. The empty entry page shows its mode's name.
final class LinkTests: XCTestCase {
    private enum Shown: Equatable {
        case capture
        case entry(String)
        case graph
    }

    private let links: [(String, Shown)] = [
        ("medata://capture", .capture),
        ("medata://entry/carbohydrate", .entry("intake")),
        ("medata://entry/insulin", .entry("insulin")),
        ("medata://entry/glucose", .entry("glucose")),
        ("medata://entry/activity", .entry("activity")),
        ("medata://graph", .graph),
    ]

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testEachLinkOpensItsDestinationFromAColdStartOverHome() throws {
        let app = XCUIApplication()
        for (link, shown) in links {
            app.terminate()
            app.open(try XCTUnwrap(URL(string: link)))
            expect(shown, in: app, after: link)
            close(shown, in: app)
            let tab = shown == .graph ? "Graph" : "Home"
            XCTAssertTrue(app.tabBars.buttons[tab].isSelected, "\(link) from a cold start is over \(tab)")
        }
    }

    @MainActor
    func testEachLinkOpensItsDestinationWithTheAppRunning() throws {
        let app = XCUIApplication()
        app.launch()
        for (link, shown) in links {
            app.tabBars.buttons["Records"].tap()
            XCTAssertTrue(app.staticTexts["RecordsPage"].waitForExistence(timeout: 5))
            try open(link, whileRunning: app)
            expect(shown, in: app, after: link)
            close(shown, in: app)
            let tab = shown == .graph ? "Graph" : "Records"
            XCTAssertTrue(app.tabBars.buttons[tab].isSelected, "after \(link) the tab is \(tab)")
            XCTAssertTrue(app.staticTexts["\(tab)Page"].exists)
        }
    }

    @MainActor
    func testAnUnknownLinkChangesNothing() throws {
        let app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["Settings"].tap()
        for link in ["medata://entry/intake", "medata://settings", "medata://entry"] {
            try open(link, whileRunning: app)
            XCTAssertTrue(app.collectionViews["SettingsPage"].waitForExistence(timeout: 5), link)
            XCTAssertTrue(app.tabBars.buttons["Settings"].isSelected, link)
            XCTAssertFalse(app.staticTexts["CapturePage"].exists, link)
            XCTAssertFalse(app.staticTexts["EntryPage"].exists, link)
        }
    }

    @MainActor
    func testALinkToAnotherDestinationReplacesTheSurfaceAndTheSameLinkChangesNothing() throws {
        let app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["Records"].tap()
        XCTAssertTrue(app.staticTexts["RecordsPage"].waitForExistence(timeout: 5))

        try open("medata://capture", whileRunning: app)
        expect(.capture, in: app, after: "capture")

        try open("medata://entry/insulin", whileRunning: app)
        expect(.entry("insulin"), in: app, after: "insulin over capture")

        try open("medata://entry/insulin", whileRunning: app)
        expect(.entry("insulin"), in: app, after: "insulin again")

        try open("medata://entry/glucose", whileRunning: app)
        expect(.entry("glucose"), in: app, after: "another mode")

        try open("medata://capture", whileRunning: app)
        expect(.capture, in: app, after: "capture over entry")

        close(.capture, in: app)
        XCTAssertTrue(app.tabBars.buttons["Records"].isSelected, "the app kept its state throughout")

        try open("medata://capture", whileRunning: app)
        expect(.capture, in: app, after: "capture")
        try open("medata://graph", whileRunning: app)
        expect(.graph, in: app, after: "graph over capture")
    }

    /// Opens the link through the system, which hands it to the running app.
    @MainActor
    private func open(_ link: String, whileRunning app: XCUIApplication) throws {
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: link)))
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5), link)
    }

    /// The destination is showing, and nothing else is presented.
    @MainActor
    private func expect(_ shown: Shown, in app: XCUIApplication, after link: String) {
        switch shown {
        case .capture:
            XCTAssertTrue(app.staticTexts["CapturePage"].waitForExistence(timeout: 5), link)
            XCTAssertFalse(app.staticTexts["EntryPage"].exists, link)
        case .entry(let mode):
            let page = app.staticTexts["EntryPage"]
            XCTAssertTrue(page.waitForExistence(timeout: 5), link)
            let showsMode = NSPredicate(format: "label == %@", mode)
            let wait = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: showsMode, object: page)], timeout: 5)
            XCTAssertEqual(wait, .completed, "\(link) shows \(page.label), not \(mode)")
            XCTAssertFalse(app.staticTexts["CapturePage"].exists, link)
        case .graph:
            XCTAssertTrue(app.staticTexts["GraphPage"].waitForExistence(timeout: 5), link)
            XCTAssertTrue(app.staticTexts["CapturePage"].waitForNonExistence(timeout: 5), link)
            XCTAssertFalse(app.staticTexts["EntryPage"].exists, link)
            XCTAssertTrue(app.tabBars.buttons["Graph"].isSelected, link)
        }
        XCTAssertFalse(app.alerts.firstMatch.exists, "no screen between the link and \(link)")
    }

    @MainActor
    private func close(_ shown: Shown, in app: XCUIApplication) {
        switch shown {
        case .capture:
            app.buttons["CaptureClose"].tap()
            XCTAssertTrue(app.staticTexts["CapturePage"].waitForNonExistence(timeout: 5))
        case .entry:
            let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
            top.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
            XCTAssertTrue(app.staticTexts["EntryPage"].waitForNonExistence(timeout: 5))
        case .graph:
            break
        }
    }
}
