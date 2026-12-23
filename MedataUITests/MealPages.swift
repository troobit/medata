import XCTest

/// Reaching the meal review and meal detail on the stub build (estimation sections 9 to 11). The
/// fixed frame gives white rice over a disc at the photo's centre. `MEDATA_ESTIMATE=meal=four` gives
/// four foods in place of it (white rice, boiled potato, milk measured as a liquid and `Unknown food`,
/// with unsupported liquid seen, from models that are not stubs), so every signal the rules allow at
/// once shows; `meal=unknown` gives one `Unknown food`, so the meal has no total.
/// `MEDATA_REFUSE_WRITES` names tables whose inserts fail, and `MEDATA_DROP_FILES` names files of a
/// meal removed as it is recorded.
extension XCUIApplication {
    /// A first launch in its own data directory.
    @MainActor
    static func meals(directory: String, environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        for (key, value) in environment {
            app.launchEnvironment[key] = value
        }
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        return app
    }

    /// Opens the capture cover and waits for the shutter to be ready.
    @MainActor
    func openCapture() {
        tabBars.firstMatch.buttons["Capture"].tap()
        XCTAssertTrue(descendants(matching: .any)["CapturePage"].waitForExistence(timeout: 5))
        let shutter = buttons["CaptureShutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        XCTAssertTrue(shutter.waitForValue("ready"), "the shutter is ready")
    }

    /// The shutter tap that completes a 1-view capture, then the review, which opens with no tap.
    @MainActor
    func takeMeal() {
        buttons["CaptureShutter"].tap()
        XCTAssertTrue(mealReview.waitForExistence(timeout: 30), "the review opens with no tap")
        XCTAssertTrue(record.waitForExistence(timeout: 5))
    }

    @MainActor var mealReview: XCUIElement {
        collectionViews["MealReviewPage"]
    }

    @MainActor var mealDetail: XCUIElement {
        collectionViews["MealDetailPage"]
    }

    @MainActor var record: XCUIElement {
        buttons["MealRecord"]
    }

    /// The first element with this identifier, of any type.
    @MainActor
    func meal(_ identifier: String) -> XCUIElement {
        descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// `Record`, then the capture cover closes. The insulin sheet that dosing may open is closed.
    @MainActor
    func recordMeal() {
        record.tap()
        XCTAssertTrue(descendants(matching: .any)["CapturePage"].waitForNonExistence(timeout: 10), "Record closes the cover")
        if entryPage.waitForExistence(timeout: 2) {
            close(.entry("insulin"))
        }
    }

    /// Opens a row's gram editor and types into it, leaving the number pad up.
    @MainActor
    func type(grams: String, inRow number: Int) {
        let amount = buttons["FoodAmount.\(number)"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        amount.tap()
        let field = textFields["FoodGrams.\(number)"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        for key in grams.map(String.init) {
            XCTAssertTrue(keyboards.keys[key].waitForExistence(timeout: 5))
            keyboards.keys[key].tap()
        }
        XCTAssertTrue(field.waitForValue(grams))
    }

    /// Taps an item of the page's menu once it has stopped moving.
    @MainActor
    func chooseFromMealMenu(_ item: String) {
        let menu = buttons["MealMenu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        let button = buttons[item].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), item)
        var frame = CGRect.null
        while button.frame != frame {
            frame = button.frame
            Thread.sleep(forTimeInterval: 0.3)
        }
        button.tap()
    }

    /// Closes an open menu by tapping the navigation bar, away from every control.
    @MainActor
    func closeMenu() {
        windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.07)).tap()
        XCTAssertTrue(buttons["MealMenu"].waitForExistence(timeout: 5))
    }

    @MainActor var changeFoodSheet: XCUIElement {
        collectionViews["ChangeFoodSheet"]
    }

    /// Opens the change-food sheet for a row and waits for its shortlist, where it has one.
    @MainActor
    func openChangeFood(_ number: Int) {
        buttons["FoodName.\(number)"].tap()
        XCTAssertTrue(changeFoodSheet.waitForExistence(timeout: 5))
    }

    /// Types into the sheet's search field.
    @MainActor
    func searchFoods(_ text: String) {
        let field = searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(text)
    }

    /// Deletes what was typed into the sheet's search field.
    @MainActor
    func clearSearch() {
        let field = searchFields.firstMatch
        let typed = (field.value as? String) ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: typed.count))
    }

    /// Scrolls the change-food sheet until `element` can be tapped.
    @MainActor
    func scrollSheet(to element: XCUIElement) {
        for _ in 0..<8 where !(element.exists && element.isHittable) {
            changeFoodSheet.swipeUp()
        }
        XCTAssertTrue(element.isHittable, element.description)
    }

    /// The numbers of the food rows on screen, top to bottom.
    @MainActor var foodRowNumbers: [Int] {
        descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'FoodName.'")).allElementsBoundByIndex
            .sorted { $0.frame.minY < $1.frame.minY }
            .compactMap { Int($0.identifier.dropFirst("FoodName.".count)) }
    }

    /// The meal's value line on the Records tab.
    @MainActor
    func recordsMealRow() -> XCUIElement {
        tabBars.firstMatch.buttons["Records"].tap()
        let row = buttons["RecordRow.meal"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        return row
    }

    /// Opens meal detail from the Records tab.
    @MainActor
    func openMealDetail() {
        recordsMealRow().tap()
        XCTAssertTrue(mealDetail.waitForExistence(timeout: 5))
    }
}

extension XCUIElement {
    /// Waits for the accessibility value to read `value`.
    @MainActor
    func waitForValue(_ value: String, timeout: TimeInterval = 10) -> Bool {
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: self)
        return XCTWaiter().wait(for: [shown], timeout: timeout) == .completed
    }

    /// Waits for the label to change from `old` and gives the new one.
    @MainActor
    func label(changedFrom old: String, timeout: TimeInterval = 5) -> String {
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", old), object: self)
        _ = XCTWaiter().wait(for: [changed], timeout: timeout)
        return label
    }
}

/// The files of the app's meals under a test's data directory.
enum MealFiles {
    static func meals(in directory: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: "\(directory)/meals")) ?? []
    }

    static func files(of meal: String, in directory: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: "\(directory)/meals/\(meal)")) ?? []).sorted()
    }
}
