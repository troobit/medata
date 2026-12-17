import XCTest

final class LinkTests: XCTestCase {
    /// Each link with the page it shows and, for an entry link, the mode name the page shows.
    private static let links: [(url: String, page: String, mode: String?)] = [
        ("medata://capture", "page.capture", nil),
        ("medata://entry/carbohydrate", "page.entry", "Intake"),
        ("medata://entry/insulin", "page.entry", "Insulin"),
        ("medata://entry/glucose", "page.entry", "Glucose"),
        ("medata://entry/activity", "page.entry", "Activity"),
        ("medata://graph", "page.graph", nil)
    ]

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testEachLinkOpensItsDestinationFromAColdStart() throws {
        let app = XCUIApplication()
        for link in Self.links {
            app.terminate()
            app.open(try XCTUnwrap(URL(string: link.url)))
            assertShows(link, in: app)

            // A surface opened from a cold start is over Home.
            if link.page != "page.graph" {
                app.buttons["close"].tap()
                XCTAssertTrue(app.buttons["tab.home"].waitForExistence(timeout: 5), link.url)
                XCTAssertTrue(app.buttons["tab.home"].isSelected, link.url)
            }
        }
    }

    @MainActor
    func testEachLinkOpensItsDestinationFromAWarmStart() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["tab.records"].waitForExistence(timeout: 10))
        app.buttons["tab.records"].tap()
        XCTAssertTrue(app.staticTexts["page.records"].waitForExistence(timeout: 5))

        for link in Self.links where link.page != "page.graph" {
            openWarm(link.url)
            assertShows(link, in: app)

            // Closing leaves the tab as it was.
            app.buttons["close"].tap()
            XCTAssertTrue(app.buttons["tab.records"].waitForExistence(timeout: 5), link.url)
            XCTAssertTrue(app.buttons["tab.records"].isSelected, link.url)
        }

        openWarm("medata://graph")
        XCTAssertTrue(app.staticTexts["page.graph"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tab.graph"].isSelected)
    }

    @MainActor
    func testAnUnknownLinkChangesNothing() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["tab.records"].waitForExistence(timeout: 10))
        app.buttons["tab.records"].tap()
        XCTAssertTrue(app.staticTexts["page.records"].waitForExistence(timeout: 5))

        for url in ["medata://settings", "medata://entry/intake", "medata://entry"] {
            openWarm(url)
            XCTAssertFalse(app.buttons["close"].waitForExistence(timeout: 2), url)
            XCTAssertTrue(app.buttons["tab.records"].isSelected, url)
        }
    }

    @MainActor
    func testALinkToAnotherDestinationReplacesTheSurfaceAndTheSameLinkChangesNothing() {
        let app = XCUIApplication()
        app.launch()
        let capture = Self.links[0]
        let insulin = Self.links[2]
        let glucose = Self.links[3]

        openWarm(capture.url)
        assertShows(capture, in: app)

        // Over the cover: another destination replaces it.
        openWarm(insulin.url)
        assertShows(insulin, in: app)
        XCTAssertFalse(app.staticTexts["page.capture"].exists)

        // Another mode of the entry sheet is another destination.
        openWarm(glucose.url)
        assertShows(glucose, in: app)

        // The same link again: the sheet stays as it is, without closing and opening again.
        openWarm(glucose.url)
        XCTAssertFalse(app.staticTexts["page.entry"].waitForNonExistence(timeout: 2))
        assertShows(glucose, in: app)

        // Over the sheet: another destination replaces it.
        openWarm(capture.url)
        assertShows(capture, in: app)
        XCTAssertFalse(app.staticTexts["page.entry"].exists)

        openWarm(capture.url)
        XCTAssertFalse(app.staticTexts["page.capture"].waitForNonExistence(timeout: 2))
    }

    /// Opens a link in the app as it is running. `XCUIApplication.open` starts the app afresh, so it is the cold start.
    @MainActor
    private func openWarm(_ url: String, line: UInt = #line) {
        do {
            try XCUIDevice.shared.system.open(XCTUnwrap(URL(string: url)))
        } catch {
            XCTFail("\(url): \(error)", line: line)
        }
    }

    @MainActor
    private func assertShows(
        _ link: (url: String, page: String, mode: String?), in app: XCUIApplication, line: UInt = #line
    ) {
        let page = app.staticTexts[link.page]
        XCTAssertTrue(page.waitForExistence(timeout: 10), link.url, line: line)
        if let mode = link.mode {
            let inMode = NSPredicate(format: "label == %@", mode)
            wait(for: [expectation(for: inMode, evaluatedWith: page)], timeout: 5)
        }
    }
}
