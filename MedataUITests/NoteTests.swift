import XCTest

/// The note affordance and its sheet over the app's screens, on the stub models (training 10.1, 10.3, 10.7 to 10.10).
final class NoteTests: MealTestCase {
    private let developer = ["-developerMode", "YES"]

    @MainActor
    func testANoteOnTheCameraTheReviewAndTheMeal() throws {
        let app = try launch(arguments: developer)
        _ = enabledShutter(in: app)
        let camera = try write("Level hard to read", over: app)
        XCTAssertEqual(camera.screen, "Capture")
        XCTAssertNil(camera.link)

        capture(in: app)
        let shown = grams(record(in: app).label)
        let review = try write("Rice, not dal", stating: "47", over: app)
        XCTAssertEqual(review.screen, "Capture/MealReview")
        XCTAssertEqual(review.link?.displayed?.total.map { Int($0.rounded()) }, shown)
        XCTAssertEqual(review.link?.statedCarbohydrate, 47)
        XCTAssertEqual(grams(record(in: app).label), shown, "the review is as it was")

        recordAndOpenDetail(in: app)
        let detail = try write("Still rice", stating: "", over: app)
        XCTAssertEqual(detail.screen, "MealDetail")
        XCTAssertNotNil(detail.link?.attempt)
        XCTAssertEqual(detail.link?.attempt, review.link?.attempt, "the attempt is the meal's identity")
        XCTAssertNil(detail.link?.statedCarbohydrate)
        XCTAssertTrue(app.collectionViews["MealDetailPage"].exists)
    }

    @MainActor
    func testANoteOnARefusalNamesTheAttempt() throws {
        let app = try launch("refuse-noScale", arguments: developer)
        enabledShutter(in: app).tap()
        XCTAssertTrue(app.descendants(matching: .any)["RefusalOverlay"].waitForExistence(timeout: 20))
        let note = try write("A card lay by the plate", stating: "0", over: app)
        XCTAssertEqual(note.screen, "Capture")
        XCTAssertNotNil(note.link?.attempt)
        XCTAssertEqual(note.link?.statedCarbohydrate, 0)
        XCTAssertTrue(app.descendants(matching: .any)["RefusalOverlay"].exists)
    }

    @MainActor
    func testANoteOverTheEntrySheetLeavesItsTypedValueAndItsKeyboard() throws {
        let app = try home()
        try open("medata://entry/insulin", in: app)
        XCTAssertTrue(app.keyboards.keys["6"].waitForExistence(timeout: 5))
        app.keyboards.keys["6"].tap()
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 6 U bolus")
        let note = try write("Six units", over: app)
        XCTAssertEqual(note.screen, "Entry/insulin")
        XCTAssertNil(note.link)
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 6 U bolus")
        XCTAssertTrue(app.keyboards.keys["0"].waitForExistence(timeout: 5), "the number pad is the entry sheet's again")
        app.keyboards.keys["0"].tap()
        XCTAssertEqual(app.buttons["EntrySave"].label, "Save 60 U bolus")
    }

    /// The switch itself is used: the launch argument would stand over what it stores.
    @MainActor
    func testTheAffordanceIsOnTabsAndPushedPagesAndComesAndGoesWithDeveloperMode() throws {
        let app = try launch()
        let affordance = app.buttons["NoteAffordance"]
        XCTAssertFalse(affordance.exists)
        app.buttons["CaptureClose"].tap()
        expectCoverClosed(in: app)
        XCTAssertFalse(affordance.exists)
        app.tabBars.buttons["Settings"].tap()
        app.collectionViews["SettingsPage"].buttons["SettingsRow.developer"].tap()
        let toggle = app.switches["DeveloperModeSwitch"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertFalse(affordance.exists)
        toggle.switches.firstMatch.tap()
        XCTAssertEqual(try write("Rows out of order", over: app).screen, "Settings/Developer")

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.collectionViews["SettingsPage"].waitForExistence(timeout: 5))
        XCTAssertEqual(try write("Back again", over: app).screen, "Settings", "the page beneath the one that went")
        app.tabBars.buttons["Home"].tap()
        XCTAssertEqual(try write("Header clipped", over: app).screen, "Home")

        app.tabBars.buttons["Settings"].tap()
        app.collectionViews["SettingsPage"].buttons["SettingsRow.developer"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.switches.firstMatch.tap()
        expectGone(affordance)
    }

    @MainActor
    func testTheAffordanceIsDraggedAndStaysWhereItIsDropped() throws {
        let app = try home()
        let affordance = app.buttons["NoteAffordance"]
        XCTAssertTrue(affordance.waitForExistence(timeout: 5))
        let start = affordance.frame
        let screen = app.windows.firstMatch.frame
        let target = app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.6))
        affordance.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.1, thenDragTo: target)
        let dropped = affordance.frame
        XCTAssertGreaterThan(dropped.minX, start.minX + 50, "it moved")
        XCTAssertGreaterThan(dropped.minY, start.minY + 50, "it moved")
        XCTAssertTrue(screen.contains(dropped), "on the screen")
        XCTAssertFalse(app.collectionViews["NotePage"].exists, "a drag opens nothing")

        app.tabBars.buttons["Settings"].tap()
        XCTAssertEqual(affordance.frame, dropped, "over another tab")
        try open("medata://entry/insulin", in: app)
        XCTAssertTrue(app.buttons["EntrySave"].waitForExistence(timeout: 5))
        XCTAssertEqual(affordance.frame, dropped, "over a sheet")
        app.buttons["EntryClose"].tap()

        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let turned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let screen = app.windows.firstMatch.frame
            return screen.width > screen.height && screen.contains(affordance.frame)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [turned], timeout: 5), .completed, "on the screen when the phone is turned")
        raise(over: app)
    }

    @MainActor
    func testALinkWaitsForTheNoteAndClosingUnsavedKeepsNone() throws {
        let app = try home()
        raise(over: app)
        app.textFields["NoteText"].typeText("Half a th")
        try open("medata://graph", in: app)
        sleep(2)
        XCTAssertTrue(app.collectionViews["NotePage"].exists, "the link waits")
        app.buttons["NoteClose"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["GraphPage"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Graph"].isSelected)
        XCTAssertEqual(notes(), [])
    }

    private struct Note: Decodable {
        struct Link: Decodable {
            struct Displayed: Decodable { let total: Double? }

            let attempt: String?
            let displayed: Displayed?
            let statedCarbohydrate: Int?
        }

        struct Screenshot: Decodable { let file: String }

        let screen: String
        let text: String
        let screenshot: Screenshot?
        let link: Link?
    }

    /// Developer mode on, over Home.
    @MainActor
    private func home() throws -> XCUIApplication {
        let app = try launch(arguments: developer)
        app.buttons["CaptureClose"].tap()
        expectCoverClosed(in: app)
        return app
    }

    @MainActor
    private func open(_ link: String, in app: XCUIApplication) throws {
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: link)))
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5), link)
    }

    /// Opens the note sheet, whose text field has the keyboard.
    @MainActor
    private func raise(over app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let affordance = app.buttons["NoteAffordance"]
        XCTAssertTrue(affordance.waitForExistence(timeout: 5), "the affordance is on this screen", file: file, line: line)
        affordance.tap()
        XCTAssertTrue(app.collectionViews["NotePage"].waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), file: file, line: line)
    }

    /// Writes a note over what shows, saves it and reads its file. The carbohydrate field is there only
    /// where the note is about something; no digits leave it empty.
    @MainActor
    private func write(
        _ text: String, stating carbohydrate: String? = nil, over app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) throws -> Note {
        let before = Set(notes())
        raise(over: app, file: file, line: line)
        app.textFields["NoteText"].typeText(text)
        let field = app.textFields["Carbohydrate"]
        XCTAssertEqual(field.exists, carbohydrate != nil, "the carbohydrate field", file: file, line: line)
        if let digits = carbohydrate, !digits.isEmpty {
            field.tap()
            for digit in digits { app.keyboards.keys[String(digit)].tap() }
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = text
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["NoteSave"].tap()
        expectGone(app.collectionViews["NotePage"], file: file, line: line)

        let new = Set(notes()).subtracting(before)
        XCTAssertEqual(new.count, 2, "a note and its screenshot", file: file, line: line)
        let json = try XCTUnwrap(new.first { $0.hasSuffix(".json") }, file: file, line: line)
        let note = try JSONDecoder().decode(Note.self, from: Data(contentsOf: URL(filePath: "\(folder)/\(json)")))
        XCTAssertEqual(note.text, text, file: file, line: line)
        let picture = try XCTUnwrap(note.screenshot, file: file, line: line)
        let kept = XCTAttachment(contentsOfFile: URL(filePath: "\(folder)/\(picture.file)"))
        kept.name = "\(text), as kept"
        kept.lifetime = .keepAlways
        add(kept)
        return note
    }

    private var folder: String { "\(directory)/developer/notes" }

    private func notes() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted()
    }
}
