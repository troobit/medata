import XCTest

/// Links (platform 6.2, 6.4–6.8, 6.11, 6.12). A cold start uses `XCUIApplication.open`, which
/// relaunches the app with the link; with the app running, the system opens the link, as another
/// app would. The entry page is found by its mode.
final class LinkTests: XCTestCase {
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
            app.expect(shown, after: link)
            app.close(shown)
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
            XCTAssertTrue(app.descendants(matching: .any)["RecordsPage"].waitForExistence(timeout: 5))
            try open(link, whileRunning: app)
            app.expect(shown, after: link)
            app.close(shown)
            let tab = shown == .graph ? "Graph" : "Records"
            XCTAssertTrue(app.tabBars.buttons[tab].isSelected, "after \(link) the tab is \(tab)")
            XCTAssertTrue(app.descendants(matching: .any)["\(tab)Page"].exists)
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
            XCTAssertFalse(app.descendants(matching: .any)["CapturePage"].exists, link)
            XCTAssertFalse(app.entryPage.exists, link)
        }
    }

    @MainActor
    func testALinkToAnotherDestinationReplacesTheSurfaceAndTheSameLinkChangesNothing() throws {
        let app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["Records"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["RecordsPage"].waitForExistence(timeout: 5))

        try open("medata://capture", whileRunning: app)
        app.expect(.capture, after: "capture")

        try open("medata://entry/insulin", whileRunning: app)
        app.expect(.entry("insulin"), after: "insulin over capture")

        try open("medata://entry/insulin", whileRunning: app)
        app.expect(.entry("insulin"), after: "insulin again")

        try open("medata://entry/glucose", whileRunning: app)
        app.expect(.entry("glucose"), after: "another mode")

        try open("medata://capture", whileRunning: app)
        app.expect(.capture, after: "capture over entry")

        app.close(.capture)
        XCTAssertTrue(app.tabBars.buttons["Records"].isSelected, "the app kept its state throughout")

        try open("medata://capture", whileRunning: app)
        app.expect(.capture, after: "capture")
        try open("medata://graph", whileRunning: app)
        app.expect(.graph, after: "graph over capture")
    }

    /// Opens the link through the system, which hands it to the running app.
    @MainActor
    private func open(_ link: String, whileRunning app: XCUIApplication) throws {
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: link)))
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5), link)
    }
}
