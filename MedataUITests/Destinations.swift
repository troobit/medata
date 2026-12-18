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
            XCTAssertTrue(staticTexts["CapturePage"].waitForExistence(timeout: 5), cause)
            XCTAssertFalse(entryPage.exists, cause)
        case .entry(let mode):
            XCTAssertTrue(entryPage(mode).waitForExistence(timeout: 5), "\(cause) shows \(mode)")
            XCTAssertFalse(staticTexts["CapturePage"].exists, cause)
        case .graph:
            XCTAssertTrue(descendants(matching: .any)["GraphPage"].waitForExistence(timeout: 5), cause)
            XCTAssertTrue(staticTexts["CapturePage"].waitForNonExistence(timeout: 5), cause)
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
            XCTAssertTrue(staticTexts["CapturePage"].waitForNonExistence(timeout: 5))
        case .entry:
            tapOnceSettled(buttons["EntryClose"])
            XCTAssertTrue(entryPage.waitForNonExistence(timeout: 5))
        case .graph:
            break
        }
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
