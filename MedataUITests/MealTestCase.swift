import XCTest

/// What the meal UI tests share: a stub capture on the fixed frame, taken to the review or recorded
/// and opened in meal detail. `MEDATA_CAPTURE` chooses the scene (`Medata/App/DebugCapture.swift`):
/// the default is one disc of white rice, `plate` four foods and `unknown` one `Unknown food`.
/// Each test has a data directory of its own.
class MealTestCase: XCTestCase {
    let directory = "/tmp/medata-ui-\(UUID().uuidString)"
    /// Ratios of 10 g/U at every hour, so a meal with a total suggests a dose.
    static let ratios = #"{"ratios":{"overnight":100,"breakfast":100,"lunch":100,"dinner":100}}"#

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    /// Launches and opens the capture surface, with the ratios stored.
    @MainActor
    func launch(
        _ options: String = "1", arguments: [String] = [], refusing tables: String? = nil, resettingDefaults: Bool = true
    ) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_CAPTURE"] = options
        app.launchEnvironment["MEDATA_INSULIN_SETTINGS"] = Self.ratios
        if let tables { app.launchEnvironment["MEDATA_REFUSE_INSERTS"] = tables }
        if resettingDefaults { app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1" }
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 10))
        try openCapture(in: app)
        return app
    }

    @MainActor
    func openCapture(in app: XCUIApplication) throws {
        app.tabBars.buttons["Capture"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["CapturePage"].waitForExistence(timeout: 5))
        if app.descendants(matching: .any)["RefusalHint"].waitForExistence(timeout: 1) {
            throw XCTSkip("this build has no stub models; run the UI tests with make test-ui")
        }
    }

    /// The shutter, once every condition holds. Tapping it is the first interaction of a capture.
    @MainActor
    func enabledShutter(in app: XCUIApplication) -> XCUIElement {
        let shutter = app.buttons["CaptureShutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        wait(for: [expectation(for: NSPredicate(format: "value == 'enabled'"), evaluatedWith: shutter)], timeout: 15)
        return shutter
    }

    /// Taps the shutter and waits for the review, which opens with no interaction.
    @MainActor
    func capture(in app: XCUIApplication) {
        enabledShutter(in: app).tap()
        XCTAssertTrue(app.collectionViews["MealReviewPage"].waitForExistence(timeout: 30))
        XCTAssertTrue(record(in: app).waitForExistence(timeout: 5))
    }

    @MainActor
    func record(in app: XCUIApplication) -> XCUIElement {
        app.buttons["MealRecord"]
    }

    /// Records the review's meal and opens it in meal detail from Records.
    @MainActor
    func recordAndOpenDetail(in app: XCUIApplication) {
        record(in: app).tap()
        openDetail(in: app)
    }

    @MainActor
    func openDetail(in app: XCUIApplication) {
        let row = mealRow(in: app)
        row.tap()
        XCTAssertTrue(app.collectionViews["MealDetailPage"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["FoodRow.1"].waitForExistence(timeout: 5))
    }

    /// The meal's row on Records, once the capture cover has closed.
    @MainActor
    func mealRow(in app: XCUIApplication) -> XCUIElement {
        expectCoverClosed(in: app)
        // Where the meal suggests a dose the insulin sheet opens (dosing 8.6); it is closed here.
        if app.buttons["EntryClose"].waitForExistence(timeout: 3) {
            app.buttons["EntryClose"].tap()
            expectGone(app.buttons["EntryClose"])
        }
        XCTAssertTrue(app.tabBars.buttons["Records"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Records"].tap()
        let row = app.descendants(matching: .any)["RecordRow.meal"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        return row
    }

    /// The whole number before ` g` at the end of a label, as in `Record 47 g` and `≈ 2 spoons · 100 g`.
    func grams(_ label: String, file: StaticString = #filePath, line: UInt = #line) -> Int {
        let number = label.split(separator: " ").dropLast().last.flatMap { Int($0) }
        XCTAssertNotNil(number, "\(label) ends in grams", file: file, line: line)
        return number ?? -1
    }

    @MainActor
    func expect(_ element: XCUIElement, toMatch pattern: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "\(element) exists", file: file, line: line)
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label MATCHES %@", pattern), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [matches], timeout: 10), .completed, "\(element.label) does not match \(pattern)", file: file, line: line)
    }

    @MainActor
    func expect(_ element: XCUIElement, value pattern: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "\(element) exists", file: file, line: line)
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value MATCHES %@", pattern), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [matches], timeout: 10), .completed, "\(String(describing: element.value)) does not match \(pattern)", file: file, line: line)
    }

    @MainActor
    func expectGone(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed, "\(element) has gone", file: file, line: line)
    }

    /// The tab bar is under the capture cover until it has closed.
    @MainActor
    func expectCoverClosed(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        // Where the meal suggests a dose, the insulin sheet opens over the tab bar as the cover goes (dosing 8.6).
        let deadline = Date(timeIntervalSinceNow: 15)
        while Date() < deadline {
            if app.buttons["EntryClose"].exists || (app.tabBars.buttons["Home"].exists && app.tabBars.buttons["Home"].isHittable) { return }
            usleep(200_000)
        }
        XCTFail("the capture cover has closed", file: file, line: line)
    }

    /// A button of the change-food sheet.
    @MainActor
    func sheetButton(_ name: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let button = app.buttons[name]
        XCTAssertTrue(button.waitForExistence(timeout: 5), name, file: file, line: line)
        return button
    }

    /// Opens the page's menu and waits for an item to stop moving before it is tapped.
    @MainActor
    func menuItem(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons["MealMenu"].tap()
        let item = app.buttons[name]
        XCTAssertTrue(item.waitForExistence(timeout: 5), name)
        var frame = CGRect.null
        while frame != item.frame {
            frame = item.frame
            usleep(200_000)
        }
        return item
    }

    @MainActor
    func type(_ digits: String, in app: XCUIApplication) {
        for digit in digits {
            app.keyboards.keys[String(digit)].tap()
        }
    }

    /// Opens a row's gram editor and types whole grams, with no tap on `Done`.
    @MainActor
    func typeGrams(_ digits: String, row: Int, in app: XCUIApplication) {
        app.buttons["FoodAmount.\(row)"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        type(digits, in: app)
    }

    /// The number typed is at the row's end, where `Done` would cover it.
    @MainActor
    func expectEditorAboveTheNumberPad(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let (editor, done) = (app.textFields["GramEditor"], app.buttons["NumberFieldDone"])
        XCTAssertTrue(editor.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(done.waitForExistence(timeout: 5), file: file, line: line)
        // The list may still be moving.
        let deadline = Date(timeIntervalSinceNow: 3)
        while editor.frame.maxY > done.frame.minY, Date() < deadline { usleep(200_000) }
        attachScreenshot(of: app, named: "The editor, settled")
        XCTAssertLessThanOrEqual(editor.frame.maxY, done.frame.minY, "the editor is above the number pad and its Done", file: file, line: line)
    }

    /// Types a row's whole grams and ends the edit.
    @MainActor
    func setGrams(_ digits: String, row: Int, in app: XCUIApplication) {
        typeGrams(digits, row: row, in: app)
        app.buttons["NumberFieldDone"].tap()
    }

    /// Opens a row's sheet and chooses a food from `All foods` through the search.
    @MainActor
    func choose(_ name: String, key: String, row: Int, in app: XCUIApplication) {
        app.buttons["FoodRow.\(row)"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText(name)
        XCTAssertTrue(app.buttons["Food.\(key)"].waitForExistence(timeout: 5))
        app.buttons["Food.\(key)"].tap()
        expectGone(app.collectionViews["ChangeFoodSheet"])
    }

    /// The food rows on the screen, from the top.
    @MainActor
    func rows(in app: XCUIApplication) -> [String] {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'FoodRow.'")).allElementsBoundByIndex
            .sorted { $0.frame.minY < $1.frame.minY }.map(\.identifier)
    }

    func database() throws -> AppDatabase {
        try AppDatabase(directory: directory)
    }

    /// The folders of meals that have files.
    func mealFolders() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: "\(directory)/meals")) ?? []
    }

    @MainActor
    func attachScreenshot(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
