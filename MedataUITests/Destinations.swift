import XCTest

/// What a link or a launcher shows (platform 6.7, 7.2). The empty entry page shows its mode's name.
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
            XCTAssertFalse(staticTexts["EntryPage"].exists, cause)
        case .entry(let mode):
            let page = staticTexts["EntryPage"]
            XCTAssertTrue(page.waitForExistence(timeout: 5), cause)
            let showsMode = NSPredicate(format: "label == %@", mode)
            let wait = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: showsMode, object: page)], timeout: 5)
            XCTAssertEqual(wait, .completed, "\(cause) shows \(page.label), not \(mode)")
            XCTAssertFalse(staticTexts["CapturePage"].exists, cause)
        case .graph:
            XCTAssertTrue(staticTexts["GraphPage"].waitForExistence(timeout: 5), cause)
            XCTAssertTrue(staticTexts["CapturePage"].waitForNonExistence(timeout: 5), cause)
            XCTAssertFalse(staticTexts["EntryPage"].exists, cause)
            XCTAssertTrue(tabBars.buttons["Graph"].isSelected, cause)
        }
        XCTAssertFalse(alerts.firstMatch.exists, "no screen between \(cause) and its destination")
    }

    /// Closes the capture cover or the entry sheet as the user would.
    @MainActor
    func close(_ shown: Shown) {
        switch shown {
        case .capture:
            buttons["CaptureClose"].tap()
            XCTAssertTrue(staticTexts["CapturePage"].waitForNonExistence(timeout: 5))
        case .entry:
            let top = coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
            top.press(forDuration: 0.1, thenDragTo: coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
            XCTAssertTrue(staticTexts["EntryPage"].waitForNonExistence(timeout: 5))
        case .graph:
            break
        }
    }
}
