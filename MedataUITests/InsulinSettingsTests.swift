import XCTest

/// Insulin settings (dosing 10.1, 10.3, 10.4, 11.1, 12.2, 12.8, 12.9, 14.1). What a change stores is
/// `InsulinSettingsModelTests`' to check. `MEDATA_NOTIFICATIONS` gives a user who refuses to be
/// notified: `ask` where they have not been asked, `denied` where they have.
final class InsulinSettingsTests: XCTestCase {
    private let directory = "/tmp/medata-ui-\(UUID().uuidString)"
    private let bands = ["overnight", "breakfast", "lunch", "dinner"]

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
    }

    @MainActor
    func testEveryRowIsThereInOrder() {
        let app = launch()
        let expected = ["InsulinProduct.bolus", "InsulinProduct.basal"] + bands.map { "InsulinRatio.\($0)" }
            + ["InsulinTarget"] + bands.map { "InsulinSensitivity.\($0)" }
            + ["swim", "water polo", "cycle", "run", "walk", "gym", "other"].map { "InsulinReduction.\($0)" }
            + ["InsulinLookback", "InsulinMealStart", "InsulinMealEnd", "InsulinMealGrams", "InsulinMealClear"]
            + ["ScheduleTime.0", "ScheduleOn.0", "ScheduleUnits.0", "ScheduleKind.0", "ScheduleTime.1", "ScheduleAdd"]
            + ["ReminderInterval", "ReminderRepeats"]
        attachScreenshot(of: app, named: "Insulin settings, top")

        // The switch and the kind are beside the time and the units.
        let beside = ["ScheduleOn.0", "ScheduleKind.0"]
        var above: XCUIElement?
        for identifier in expected {
            let row = reveal(identifier, in: app)
            if let above, above.exists, !beside.contains(identifier) {
                XCTAssertLessThan(above.frame.midY, row.frame.midY, "\(identifier) is below the row before it")
            }
            above = row
        }
        attachScreenshot(of: app, named: "Insulin settings, end")

        XCTAssertEqual(reveal("ReminderInterval", in: app).label, "Interval, 30 min")
        XCTAssertEqual(app.descendants(matching: .any)["ReminderRepeats"].firstMatch.label, "Repeats, 4")
    }

    @MainActor
    func testARatioRowShowsItsBandAndTheRatioBothWaysAndKeepsNoValueOutsideItsRange() {
        let app = launch()
        let ratio = app.textFields["InsulinRatio.breakfast"]
        let per10 = app.staticTexts["InsulinRatioPer10.breakfast"]
        XCTAssertEqual(ratio.label, "Breakfast")
        XCTAssertEqual(app.staticTexts["InsulinRatioHours.breakfast"].label, "06:00–11:00")
        XCTAssertEqual(ratio.value as? String, "5.0")
        XCTAssertEqual(per10.label, "= 2.0 U per 10 g")
        XCTAssertEqual(app.staticTexts["InsulinRatioPer10.dinner"].label, "= 1.0 U per 10 g")

        type("75", into: ratio, in: app)
        XCTAssertEqual(ratio.value as? String, "7.5")
        XCTAssertEqual(per10.label, "= 1.3 U per 10 g")

        // 0.5 is below the least, and an empty field is no ratio.
        type("5", into: ratio, in: app)
        XCTAssertEqual(ratio.value as? String, "7.5")
        type("", into: ratio, in: app)
        XCTAssertEqual(ratio.value as? String, "7.5")
        XCTAssertEqual(per10.label, "= 1.3 U per 10 g")

        // Left with the number pad up, the page has stored what was typed.
        ratio.tap()
        XCTAssertTrue(app.keyboards.keys["8"].waitForExistence(timeout: 5))
        app.keyboards.keys["8"].tap()
        app.keyboards.keys["0"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        open(in: app)
        XCTAssertEqual(ratio.value as? String, "8.0")
    }

    @MainActor
    func testTheTargetASensitivityAndTheUsualMealClear() {
        let app = launch(settings: #"{"target":60,"sensitivities":{"overnight":25},"usualMeal":{"start":720,"end":780,"grams":60}}"#)
        for (identifier, set, belowTheLeast) in [("InsulinTarget", "6.0", "3"), ("InsulinSensitivity.overnight", "2.5", "0")] {
            let field = reveal(identifier, in: app, as: .textField)
            XCTAssertEqual(field.value as? String, set)
            type(belowTheLeast, into: field, in: app)
            XCTAssertEqual(field.value as? String, set, "\(identifier) keeps the value it had")
            type("", into: field, in: app)
            XCTAssertEqual(field.value as? String ?? "", "", "\(identifier) is cleared")
        }

        let clear = reveal("InsulinMealClear", in: app, as: .button)
        XCTAssertTrue(app.datePickers["InsulinMealStart"].exists)
        XCTAssertEqual(app.textFields["InsulinMealGrams"].value as? String, "60")
        clear.tap()
        XCTAssertTrue(app.datePickers["InsulinMealStart"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.datePickers["InsulinMealEnd"].exists)
        XCTAssertEqual(app.textFields["InsulinMealGrams"].value as? String ?? "", "")
        XCTAssertFalse(clear.isEnabled)

        // Set again, each time is there to be changed.
        app.buttons.matching(identifier: "InsulinMealStart").firstMatch.tap()
        XCTAssertTrue(app.datePickers["InsulinMealStart"].waitForExistence(timeout: 5))
        XCTAssertTrue(clear.isEnabled)
    }

    @MainActor
    func testAScheduledDoseIsAddedChangedSwitchedAndDeleted() {
        let app = launch()
        let add = reveal("ScheduleAdd", in: app, as: .button)
        add.tap()
        XCTAssertTrue(add.isEnabled)
        app.swipeUp()
        add.tap()
        app.swipeUp()
        XCTAssertFalse(add.isEnabled, "four doses are the most")
        XCTAssertEqual(app.switches["ScheduleOn.3"].value as? String, "0", "a new dose is off")
        attachScreenshot(of: app, named: "Four doses")

        // The last, so the number pad has it in view.
        let units = app.textFields["ScheduleUnits.3"]
        type("22", into: units, in: app)
        XCTAssertEqual(units.value as? String, "22")
        type("0", into: units, in: app)
        XCTAssertEqual(units.value as? String, "22", "no dose is of 0 U")
        let bolus = app.segmentedControls["ScheduleKind.3"].buttons["bolus"]
        bolus.tap()
        XCTAssertTrue(bolus.isSelected)

        app.datePickers["ScheduleTime.3"].buttons.firstMatch.tap()
        let wheels = app.pickerWheels
        XCTAssertTrue(wheels.firstMatch.waitForExistence(timeout: 5))
        wheels.element(boundBy: 1).adjust(toPickerWheelValue: "45")
        app.navigationBars.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(wheels.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.datePickers["ScheduleTime.3"].buttons.firstMatch.value as? String, "12:45")

        let on = app.switches["ScheduleOn.3"]
        on.tap()
        XCTAssertEqual(on.value as? String, "1")
        on.tap()
        XCTAssertEqual(on.value as? String, "0")

        app.cells.containing(.textField, identifier: "ScheduleUnits.2").firstMatch.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.textFields["ScheduleUnits.3"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.textFields["ScheduleUnits.2"].value as? String, "22", "the one below moves up")
        XCTAssertTrue(add.isEnabled)
    }

    @MainActor
    func testTheFirstDoseSwitchedOnAsksToNotifyAndOpeningThePageDoesNot() {
        let app = launch(notifications: "ask")
        let on = reveal("ScheduleOn.0", in: app, as: .switch)
        let notice = app.staticTexts["Notification access denied"]
        XCTAssertFalse(notice.waitForExistence(timeout: 2), "nothing was asked")

        // The answer is no: the state shows, and the dose is on all the same.
        on.tap()
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Open Settings"].exists)
        // The notice comes in above the doses, and can move the row off the screen.
        XCTAssertEqual(reveal("ScheduleOn.0", in: app, as: .switch).value as? String, "1")
    }

    @MainActor
    func testWithNotificationsDeniedTheNoticeIsBesideTheDosesAndADoseCanBeSwitchedOn() {
        let app = launch(notifications: "denied")
        let on = reveal("ScheduleOn.0", in: app, as: .switch)
        let notice = app.staticTexts["Notification access denied"]
        XCTAssertTrue(notice.exists)
        XCTAssertLessThan(app.buttons["InsulinMealClear"].frame.maxY, notice.frame.minY)
        XCTAssertLessThan(notice.frame.maxY, on.frame.minY)
        attachScreenshot(of: app, named: "Notifications denied")
        on.tap()
        XCTAssertEqual(on.value as? String, "1")
    }

    // MARK: Helpers

    /// The app on Insulin settings.
    @MainActor
    private func launch(settings: String? = nil, notifications: String = "denied") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launchEnvironment["MEDATA_INSULIN_SETTINGS"] = settings
        app.launchEnvironment["MEDATA_NOTIFICATIONS"] = notifications
        app.launch()
        app.tabBars.buttons["Settings"].tap()
        open(in: app)
        return app
    }

    @MainActor
    private func open(in app: XCUIApplication) {
        let row = app.collectionViews["SettingsPage"].buttons["SettingsRow.insulin"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.collectionViews["InsulinSettingsPage"].waitForExistence(timeout: 5))
    }

    /// The control, scrolled to where the list has built it.
    @MainActor
    private func reveal(_ identifier: String, in app: XCUIApplication, as type: XCUIElement.ElementType = .any) -> XCUIElement {
        let page = app.collectionViews["InsulinSettingsPage"]
        let element = page.descendants(matching: type)[identifier].firstMatch
        // Clear of the tab bar, which lies over the list's end.
        let bar = app.tabBars.firstMatch.frame.minY
        for _ in 0..<12 where !(element.exists && element.frame.maxY < bar) {
            page.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(element.exists, identifier)
        return element
    }

    /// Types into a field from empty, and ends the editing.
    @MainActor
    private func type(_ digits: String, into field: XCUIElement, in app: XCUIApplication) {
        field.tap()
        XCTAssertTrue(app.keyboards.keys["Delete"].waitForExistence(timeout: 5))
        app.keyboards.keys["Delete"].tap()
        for digit in digits {
            app.keyboards.keys[String(digit)].tap()
        }
        app.buttons["NumberFieldDone"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.keys["Delete"].waitForNonExistence(timeout: 5))
    }

    @MainActor
    private func attachScreenshot(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
