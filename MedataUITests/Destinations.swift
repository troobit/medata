import XCTest

/// What a link or a launcher shows (platform 6.7, 7.2). The entry sheet's page carries its mode's
/// name in its identifier, `EntryPage.<mode>`.
enum Shown: Equatable {
    case capture
    case entry(String)
    case graph
}

extension XCUIApplication {
    /// The destination is showing, and nothing else is presented.
    @MainActor
    func expect(_ shown: Shown, after cause: String) {
        switch shown {
        case .capture:
            XCTAssertTrue(descendants(matching: .any)["CapturePage"].waitForExistence(timeout: 5), cause)
            XCTAssertFalse(entryPage.exists, cause)
        case .entry(let mode):
            XCTAssertTrue(entryPage(mode).waitForExistence(timeout: 5), "\(cause) shows \(mode)")
            XCTAssertFalse(descendants(matching: .any)["CapturePage"].exists, cause)
        case .graph:
            XCTAssertTrue(descendants(matching: .any)["GraphPage"].waitForExistence(timeout: 5), cause)
            XCTAssertTrue(descendants(matching: .any)["CapturePage"].waitForNonExistence(timeout: 5), cause)
            XCTAssertFalse(entryPage.exists, cause)
            XCTAssertTrue(tabBars.buttons["Graph"].isSelected, cause)
        }
        XCTAssertFalse(alerts.firstMatch.exists, "no screen between \(cause) and its destination")
    }

    /// The entry sheet's page, in any mode.
    @MainActor var entryPage: XCUIElement {
        collectionViews.matching(NSPredicate(format: "identifier BEGINSWITH 'EntryPage.'")).firstMatch
    }

    /// The entry sheet's page in one mode: `intake`, `carbohydrate`, `insulin`, `glucose` or `activity`.
    @MainActor
    func entryPage(_ mode: String) -> XCUIElement {
        collectionViews["EntryPage.\(mode)"]
    }

    /// Closes the capture cover or the entry sheet as the user would.
    @MainActor
    func close(_ shown: Shown) {
        switch shown {
        case .capture:
            tapOnceSettled(buttons["CaptureClose"])
            XCTAssertTrue(descendants(matching: .any)["CapturePage"].waitForNonExistence(timeout: 5))
        case .entry:
            tapOnceSettled(buttons["EntryClose"])
            XCTAssertTrue(entryPage.waitForNonExistence(timeout: 5))
        case .graph:
            break
        }
    }

    /// Turns the hour of the entry sheet's time from the one it shows, `time`, through each of `hours`.
    ///
    /// Each is the hour next to the one before. Given one two hours away, `adjust` sends a change for
    /// each hour within a few milliseconds, which a touch on the wheel does not, and SwiftUI's
    /// `DatePicker` keeps the first.
    @MainActor
    func turnEntryTime(showing time: String, through hours: [String]) {
        let shown = datePickers["EntryTime"].buttons.matching(NSPredicate(format: "label CONTAINS %@", time)).firstMatch
        XCTAssertTrue(shown.waitForExistence(timeout: 5), time)
        shown.tap()
        let wheel = pickerWheels.firstMatch
        XCTAssertTrue(wheel.waitForExistence(timeout: 5))
        hours.forEach(wheel.adjust(toPickerWheelValue:))
        // The row left of its date and time does nothing itself, on the preset list and on a form alike.
        datePickers["EntryTime"].coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: -60, dy: 0)).tap()
        XCTAssertTrue(wheel.waitForNonExistence(timeout: 5))
    }

    /// Taps a control once it has stopped moving. A sheet takes a tap on its Close button while it
    /// is still sliding in, from a cold start, and then stays open.
    @MainActor
    private func tapOnceSettled(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        var frame = CGRect.null
        while element.frame != frame {
            frame = element.frame
            Thread.sleep(forTimeInterval: 0.3)
        }
        element.tap()
    }
}

enum QuickAction {
    /// Goes to the Home Screen, holds Medata's icon and chooses the action from its menu.
    @MainActor
    static func choose(_ action: String) {
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let icon = springboard.icons["Medata"].firstMatch
        XCTAssertTrue(icon.waitForExistence(timeout: 10), "Medata is on the Home Screen")
        for _ in 0..<5 where !icon.isHittable {
            springboard.swipeLeft()
        }
        icon.press(forDuration: 1.2)
        let button = springboard.buttons[action]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "\(action) is in the icon's menu")
        button.tap()
    }
}
