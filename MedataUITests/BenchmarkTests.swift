import XCTest

/// The Benchmark page (training section 14) on the stub build. A stub meal is never scored (1.5), so
/// the meals scored here are rows the test writes with `bundled` models.
final class BenchmarkTests: MealTestCase {
    private static let developer = ["-developerMode", "YES"]
    /// On the scoring side of the calibration split (7.6): the first byte of the hash is odd.
    private static let (newest, middle, oldest, partial) = (id(1), id(5), id(6), id(7))
    /// On its fit side.
    private static let fit = id(2)

    private static func id(_ number: Int) -> String {
        "00000000-0000-4000-8000-00000000000\(number)"
    }

    /// The empty state, then the whole page over four scored meals and three that are not.
    @MainActor
    func testThePageShowsTheFiguresByMethodAndByTierAndTheMealsTheyRestOn() throws {
        var app = launchHome()
        openBenchmark(in: app)
        XCTAssertTrue(app.staticTexts["No weighed meals"].waitForExistence(timeout: 5))
        XCTAssertFalse(element("BenchmarkSelection", in: app).exists)
        app.terminate()

        try writeMeals()
        app = launchHome()
        openBenchmark(in: app)
        // 51 g against 45 and 30 g against 40.
        expect(element("BenchmarkMethod.oneView.depth", in: app), toMatch: "depth, chosen in 2 of 2, Scored meals, 2, Mean error, 8 g ± 4 g, "
            + "Mean percentage error, 19 %, Within ± 10 g, 100 %, Completed, 67 % of 3 attempts")
        XCTAssertFalse(app.staticTexts["No weighed meals"].exists)
        // One scored meal, and not the method its estimate showed: no mark and no error figure.
        expect(element("BenchmarkMethod.oneView.fused", in: app), toMatch: "fused, Scored meals, 1, Completed, 33 % of 3 attempts")
        attachScreenshot(of: app, named: "Benchmark")
        expect(scrolled("BenchmarkMethod.twoView.depth", in: app), toMatch: "depth, chosen in 1 of 1, Scored meals, 1, Completed, 100 % of 1 attempt")
        expect(scrolled("BenchmarkTier.oneView.Moderate", in: app), toMatch: "Moderate, Scored meals, 2, Mean error, 8 g, Within ± 10 g, 100 %")
        expect(scrolled("BenchmarkTier.twoView.Low", in: app), toMatch: "Low, Scored meals, 1")
        expect(scrolled("BenchmarkSelection", in: app), toMatch: "Meals were weighed when the developer chose to, not on days fixed in advance\\.")
        expect(scrolled("BenchmarkFit", in: app), toMatch: "Kept for calibration, not scored, 1")
        expect(scrolled("BenchmarkPartial", in: app), toMatch: "Partly weighed, not scored, 1")

        // Newest first, across the two paths.
        let meals = app.buttons.matching(identifier: "BenchmarkMeal")
        for _ in 0..<6 where meals.count < 3 { app.swipeUp() }
        XCTAssertEqual(meals.count, 3)
        let when = "[0-9]{1,2} [A-Z][a-z]+ [0-9]{4}, [0-9]{2}:[0-9]{2}"
        expect(meals.element(boundBy: 0), toMatch: "Estimated 60 g · weighed 60 g, \(when), 0 g")
        expect(meals.element(boundBy: 1), toMatch: "Estimated 51 g · weighed 45 g, \(when), \\+6 g")
        expect(meals.element(boundBy: 2), toMatch: "Estimated 30 g · weighed 40 g, \(when), −10 g")
        attachScreenshot(of: app, named: "Benchmark meals")
    }

    /// 14.6 and 14.8: a row opens the meal, and weights saved there change the page behind it.
    @MainActor
    func testWeightsSavedInAMealOpenedFromThePageChangeItsFigures() throws {
        launchHome().terminate()
        try writeMeals()
        let app = launchHome()
        openBenchmark(in: app)
        let meals = app.buttons.matching(identifier: "BenchmarkMeal")
        XCTAssertTrue(element("BenchmarkMethod.oneView.depth", in: app).waitForExistence(timeout: 5))
        for _ in 0..<8 where meals.count < 3 { app.swipeUp() }
        expect(meals.element(boundBy: 1), toMatch: "Estimated 51 g · weighed 45 g.*")
        meals.element(boundBy: 1).tap()
        XCTAssertTrue(app.collectionViews["MealDetailPage"].waitForExistence(timeout: 5))

        menuItem("Weighed mass", in: app).tap()
        let field = app.textFields["WeighedFood.white_rice"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "150")
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        type("200", in: app)
        app.buttons["WeighedMassSave"].tap()
        expectGone(app.collectionViews["WeighedMassSheet"])
        app.navigationBars.buttons.firstMatch.tap()

        // 200 g of the build's white rice is 62.2 g.
        expect(meals.element(boundBy: 1), toMatch: "Estimated 51 g · weighed 62 g, .*, −11 g")
        let depth = element("BenchmarkMethod.oneView.depth", in: app)
        for _ in 0..<8 where !depth.exists { app.swipeDown() }
        expect(depth, toMatch: ".*Mean error, 11 g ± 1 g, .*Within ± 10 g, 50 %.*")
    }

    // MARK: Steps

    @MainActor
    private func launchHome() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = Self.developer
        app.launchEnvironment["MEDATA_DIRECTORY"] = directory
        app.launchEnvironment["MEDATA_RESET_DEFAULTS"] = "1"
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["HomePage"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func openBenchmark(in app: XCUIApplication) {
        app.tabBars.buttons["Settings"].tap()
        let row = app.collectionViews["SettingsPage"].buttons["SettingsRow.benchmark"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.collectionViews["BenchmarkPage"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    /// The element once the list, which builds only the rows on screen, has been scrolled to it.
    @MainActor
    private func scrolled(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let element = element(identifier, in: app)
        for _ in 0..<6 where !element.exists { app.swipeUp() }
        return element
    }

    // MARK: Rows

    /// Three scored meals; one on the fit side, one partly weighed and one estimated by a stub; and
    /// the attempts of the four that count, with a refusal.
    private func writeMeals() throws {
        let database = try database()
        try database.execute([
            meal(Self.oldest, day: 24, volumes: ["depth": 100], weighed: 40),
            meal(Self.middle, day: 25, volumes: ["depth": 170, "fused": 200], weighed: 45),
            meal(Self.newest, day: 26, path: "twoView", confidence: 0.3, volumes: ["depth": 200], weighed: 60),
            meal(Self.fit, day: 22, volumes: ["depth": 200], weighed: 10),
            meal(Self.partial, day: 21, volumes: ["depth": 200], weighed: nil),
            // The scoring side again, so only its model keeps it out.
            meal(Self.id(9), day: 20, source: "stub", volumes: ["depth": 200], weighed: 10),
            attempt(Self.oldest, choosable: #"["depth"]"#), attempt(Self.middle, choosable: #"["depth","fused"]"#),
            attempt(Self.newest, path: "twoView", choosable: #"["depth"]"#), attempt(Self.id(8), result: "refusal", choosable: "[]"),
            attempt(Self.id(9), bundled: 0, choosable: #"["depth"]"#),
        ].joined())
        XCTAssertEqual(try database.rows(in: "weighed_record"), 6)
    }

    /// A recorded meal of one food, whose carbohydrate by a method is 30 g for each 100 cm³.
    /// - `weighed`: in grams of carbohydrate; nothing for a record with a food that was not weighed.
    private func meal(
        _ id: String, day: Int, path: String = "oneView", source: String = "bundled", confidence: Double = 0.61, volumes: [String: Double], weighed: Double?
    ) -> String {
        let time = 1_787_600_000_000 + Int64(day) * 86_400_000
        let value = #"{"source":"test","value":"#
        let composition = "{" + [("density", 1), ("energy", 500), ("carbohydrate", 30), ("protein", 3), ("fat", 1)]
            .map { "\"\($0)\":\(value)\($1)}" }.joined(separator: ",") + "}"
        let foods = weighed.map { #"[{"carbohydrate":\#($0),"food":"white_rice","grams":150}]"# }
            ?? #"[{"carbohydrate":45,"food":"white_rice","grams":150},{"food":"milk"}]"#
        let grams = volumes["depth", default: 0]
        return """
            INSERT INTO event (id, type, time, zone, zone_offset, value) VALUES ('\(id)', 'meal', \(time), 'Europe/Dublin', 3600, \(grams * 0.3));
            INSERT INTO meal (event, path, chosen_method, estimate_order, carbohydrate, plate_mass, fat, confidence, tilt_deviation_top,
                unsupported_liquid, stub, food_list_version, food_database_edition, build_stamp, segmenter_input_side, photo_width, photo_height)
                VALUES ('\(id)', '\(path)', 'depth', '{"bounds":{},"entries":[{"method":"depth"}],"setByUser":false}', \(grams * 0.3), \(grams), 1,
                \(confidence), 1, 0, \(source == "stub" ? 1 : 0), 'test', 'test', 'test', 641, 4032, 3024);
            INSERT INTO meal_model VALUES ('\(id)', 'segmenter', '\(source)', 'test');
            INSERT INTO meal_food (event, number, origin, food, name, kind, volume, mass, carbohydrate, density, composition)
                VALUES ('\(id)', 1, 'device', 'white_rice', 'White rice', 'solid', \(grams), \(grams), \(grams * 0.3), 1, '\(composition)');
            INSERT INTO weighed_record VALUES ('\(id)', \(time), 'test', \(weighed == nil ? 0 : 1), '\(foods)');

            """ + volumes.sorted { $0.key < $1.key }.map { method, volume in
                "INSERT INTO meal_food_method (event, number, method, volume, factor) VALUES ('\(id)', 1, '\(method)', \(volume), 1);\n"
            }.joined()
    }

    /// The row of an attempt in the estimation log, with the one member of its entry the page reads.
    private func attempt(_ id: String, path: String = "oneView", result: String = "estimate", bundled: Int = 1, choosable: String) -> String {
        """
        INSERT INTO estimation_log (attempt, time, result, path, models_bundled, bundle, entry)
            VALUES ('\(id)', 0, '\(result)', '\(path)', \(bundled), 'off', '{"choosableMethods":\(choosable)}');

        """
    }
}
