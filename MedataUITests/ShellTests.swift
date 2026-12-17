import XCTest

final class ShellTests: XCTestCase {
    private static let tabs = ["home", "graph", "records", "settings"]

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testLaunchesToHomeWithFourTabsAndCapture() {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.staticTexts["page.home"].waitForExistence(timeout: 10))
        for tab in Self.tabs + ["capture"] {
            XCTAssertTrue(app.buttons["tab.\(tab)"].waitForExistence(timeout: 5), tab)
        }
        XCTAssertTrue(app.buttons["tab.home"].isSelected)
    }

    @MainActor
    func testCaptureFromEachTabShowsTheCoverAndCloseReturnsToThatTab() {
        let app = XCUIApplication()
        app.launch()

        for tab in Self.tabs {
            app.buttons["tab.\(tab)"].tap()
            XCTAssertTrue(page(tab, in: app).waitForExistence(timeout: 5), tab)

            app.buttons["tab.capture"].tap()
            XCTAssertTrue(app.staticTexts["page.capture"].waitForExistence(timeout: 5), tab)
            XCTAssertFalse(app.buttons["tab.\(tab)"].isHittable, "the tab bar is hidden under the cover")

            app.buttons["close"].tap()
            XCTAssertTrue(page(tab, in: app).waitForExistence(timeout: 5), tab)
            XCTAssertTrue(app.buttons["tab.\(tab)"].isSelected, tab)
            XCTAssertFalse(app.buttons["tab.capture"].isSelected, tab)
        }
    }

    /// A tab's page by its identifier. An empty page is a text; Settings is a list.
    @MainActor
    private func page(_ tab: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "page.\(tab)").firstMatch
    }

    @MainActor
    func testRendersDarkWithTheDeviceSetToLight() throws {
        XCUIDevice.shared.appearance = .light
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["page.home"].waitForExistence(timeout: 10))

        // The empty Home page is almost all background, so its average brightness tells dark from light.
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(
            CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let brightness = (Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2])) / 3
        XCTAssertLessThan(brightness, 64)
    }
}
