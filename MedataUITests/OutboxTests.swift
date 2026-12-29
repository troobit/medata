import XCTest

/// When the app publishes what a wired pull may copy, and when it takes in what a pull left, on the
/// stub models (training 15.1, 15.2, 15.9; training design, Outbox and inbox).
final class OutboxTests: MealTestCase {
    @MainActor
    func testABundleAndLeavingTheAppPublishWhatWasCollectedAndReturningRemovesWhatWasPulled() throws {
        let app = try launch(arguments: ["-developerMode", "YES"])
        try expectPublished { $0.developerMode && $0.bundles.isEmpty }
        capture(in: app)
        try expect("written", from: "SELECT bundle FROM estimation_log")
        // As soon as the bundle is written, with the app still open (15.12), and again as it leaves.
        let open = try expectPublished { !$0.bundles.isEmpty }
        XCUIDevice.shared.press(.home)
        let listed = try expectPublished { $0.id != open.id && !$0.bundles.isEmpty }
        XCTAssertEqual(files("outbox"), ["manifest.json", "medata.sqlite"])
        XCTAssertEqual(listed.bundles.map { "\($0.attempt).medatabundle" }, files("bundles"))

        let pulled = try JSONEncoder().encode(["bundles": listed.bundles])
        try FileManager.default.createDirectory(atPath: "\(directory)/developer/inbox", withIntermediateDirectories: true)
        try pulled.write(to: URL(filePath: "\(directory)/developer/inbox/pulled-1.json"))
        try Data().write(to: URL(filePath: "\(directory)/developer/inbox/pulled-1.ready"))
        app.activate()
        expectFiles("inbox", [])
        XCTAssertEqual(files("bundles"), [])

        // The meal's deletion takes what was published before it.
        recordAndOpenDetail(in: app)
        menuItem("Delete", in: app).tap()
        expectFiles("outbox", [])
    }

    @MainActor
    func testTheDeveloperModeSwitchPublishesAndSoDoesDeletingWhatWasCollected() throws {
        let app = try launch()
        XCTAssertFalse(try expectPublished { _ in true }.developerMode)
        XCTAssertEqual(files("outbox"), ["manifest.json"])
        app.buttons["CaptureClose"].tap()
        expectCoverClosed(in: app)
        app.tabBars.buttons["Settings"].tap()
        app.collectionViews["SettingsPage"].buttons["SettingsRow.developer"].tap()
        let toggle = app.switches["DeveloperModeSwitch"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.switches.firstMatch.tap()
        let on = try expectPublished { $0.developerMode }
        XCTAssertEqual(files("outbox"), ["manifest.json", "medata.sqlite"])

        app.buttons["DeleteCollectedData"].tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Delete collected data' AND identifier != 'DeleteCollectedData'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        try expectPublished { $0.developerMode && $0.id != on.id }

        toggle.switches.firstMatch.tap()
        try expectPublished { !$0.developerMode }
        expectFiles("outbox", ["manifest.json"])
    }

    private struct Manifest: Decodable {
        struct Bundle: Codable {
            let attempt: String
            let bytes: Int
            let sha256: String
        }

        let id: String
        let developerMode: Bool
        let bundles: [Bundle]
    }

    private struct NotPublished: Error {}

    /// Reads the manifest again until it is as asked.
    @discardableResult
    private func expectPublished(_ isAsked: (Manifest) -> Bool, file: StaticString = #filePath, line: UInt = #line) throws -> Manifest {
        let deadline = Date(timeIntervalSinceNow: 15)
        repeat {
            if let data = FileManager.default.contents(atPath: "\(directory)/developer/outbox/manifest.json") {
                let manifest = try JSONDecoder().decode(Manifest.self, from: data)
                if isAsked(manifest) { return manifest }
            }
            usleep(200_000)
        } while Date() < deadline
        XCTFail("the manifest is published", file: file, line: line)
        throw NotPublished()
    }

    private func files(_ folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: "\(directory)/developer/\(folder)")) ?? []).sorted()
    }

    private func expectFiles(_ folder: String, _ names: [String], file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date(timeIntervalSinceNow: 15)
        while files(folder) != names, Date() < deadline { usleep(200_000) }
        XCTAssertEqual(files(folder), names, folder, file: file, line: line)
    }

    private func expect(_ text: String, from sql: String) throws {
        let database = try database()
        let deadline = Date(timeIntervalSinceNow: 15)
        while try database.text(sql) != text, Date() < deadline { usleep(200_000) }
        XCTAssertEqual(try database.text(sql), text)
    }
}
