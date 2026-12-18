import XCTest

/// What a link or a launcher shows (platform 6.7, 7.2). An entry mode is named by its form's
/// identifier, `EntryPage-<mode>`.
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
            XCTAssertTrue(entryPage(mode).waitForExistence(timeout: 5), "\(cause) shows the \(mode) form")
            XCTAssertFalse(staticTexts["CapturePage"].exists, cause)
        case .graph:
            XCTAssertTrue(descendants(matching: .any)["GraphPage"].waitForExistence(timeout: 5), cause)
            XCTAssertTrue(staticTexts["CapturePage"].waitForNonExistence(timeout: 5), cause)
            XCTAssertFalse(entryPage.exists, cause)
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
            buttons["EntryClose"].tap()
            XCTAssertTrue(entryPage.waitForNonExistence(timeout: 5))
        case .graph:
            break
        }
    }
}

extension XCUIApplication {
    /// The entry sheet's form for `mode`: `intake` (the preset list), `carbohydrate`, `insulin`,
    /// `glucose` or `activity`.
    func entryPage(_ mode: String) -> XCUIElement {
        descendants(matching: .any)["EntryPage-\(mode)"]
    }

    /// The entry sheet, in whichever mode.
    var entryPage: XCUIElement {
        descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'EntryPage-'")).firstMatch
    }

    /// The Records timeline, with rows or without.
    var recordsPage: XCUIElement {
        descendants(matching: .any)["RecordsPage"]
    }
}
