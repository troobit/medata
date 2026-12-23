import XCTest

/// The tab bar and the capture cover (platform 6.1–6.3, 9.4). Pages are found by their
/// accessibility identifiers, whatever kind of element carries them; tab bar items by their titles.
final class ShellTests: XCTestCase {
    private let tabs = ["Home", "Graph", "Records", "Settings"]

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testLaunchesToHome() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.tabBars.buttons["Home"].isSelected)
    }

    @MainActor
    func testTabBarShowsTheFourTabsAndCapture() {
        let app = XCUIApplication()
        app.launch()
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10))
        for name in tabs + ["Capture"] {
            XCTAssertTrue(tabBar.buttons[name].exists, "\(name) is in the tab bar")
        }
        XCTAssertGreaterThan(
            tabBar.buttons["Capture"].frame.minX, tabBar.buttons["Settings"].frame.maxX,
            "Capture is set apart after the four tabs"
        )
    }

    @MainActor
    func testCaptureCoverHidesTheTabBarAndClosesToTheTabThatWasShowing() {
        let app = XCUIApplication()
        app.launch()
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10))

        for name in tabs {
            tabBar.buttons[name].tap()
            XCTAssertTrue(app.descendants(matching: .any)["\(name)Page"].waitForExistence(timeout: 5))

            tabBar.buttons["Capture"].tap()
            XCTAssertTrue(app.descendants(matching: .any)["CapturePage"].waitForExistence(timeout: 5), "cover from \(name)")
            XCTAssertFalse(tabBar.exists && tabBar.isHittable, "the tab bar is hidden under the cover")

            app.buttons["CaptureClose"].tap()
            XCTAssertTrue(app.descendants(matching: .any)["CapturePage"].waitForNonExistence(timeout: 5))
            XCTAssertTrue(app.descendants(matching: .any)["\(name)Page"].waitForExistence(timeout: 5))
            XCTAssertTrue(tabBar.buttons[name].isSelected, "back on \(name)")
            XCTAssertFalse(tabBar.buttons["Capture"].isSelected, "Capture is never shown selected")
        }
    }

    @MainActor
    func testRendersDarkWithTheDeviceInLightAppearance() {
        let device = XCUIDevice.shared
        let appearance = device.appearance
        device.appearance = .light
        defer { device.appearance = appearance }

        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 10))
        let brightness = meanBrightness(of: app.screenshot())
        XCTAssertLessThan(brightness, 0.3, "mean brightness \(brightness)")
    }

    /// Mean of the red, green and blue channels over the screen, from 0 (black) to 1 (white).
    @MainActor
    private func meanBrightness(of screenshot: XCUIScreenshot) -> Double {
        guard let image = screenshot.image.cgImage else { return 1 }
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
            context?.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        let total = stride(from: 0, to: pixels.count, by: 4).reduce(0) { sum, index in
            sum + Int(pixels[index]) + Int(pixels[index + 1]) + Int(pixels[index + 2])
        }
        return Double(total) / Double(side * side * 3 * 255)
    }
}
