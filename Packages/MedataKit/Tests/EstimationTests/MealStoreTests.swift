import Foundation
import GRDB
import Records
import Testing
@testable import Estimation

/// The meal's tables and `MealStore` (8.2, 8.6 to 8.8, 10.1, 11.3, 11.5, 12.9).
struct MealStoreTests {
    struct Refused: Error {}

    // MARK: Insert and read

    @Test func insertThenReadGivesTheEstimateCorrectionsAndRemoteRecord() async throws {
        let meals = try MealDatabase()
        let draft = MealDrafts.draft()
        try meals.insert(draft)

        let meal = try #require(try await meals.store.meal(draft.id))
        #expect(meal.estimate == MealDrafts.stored(draft.estimate))
        #expect(meal.corrections == draft.corrections)
        #expect(meal.remote == draft.remote)
        #expect(meal.displayOrientation == draft.input.top.displayOrientation && meal.event.id == draft.id)
        #expect(meal.event.time == draft.input.top.takenAt)
        #expect(try await meals.store.meal(UUID()) == nil)
    }

    @Test func aMaskFileReadsBackWithItsClassesAndThePhotosScale() throws {
        let mask = Scores.mask(width: 7, height: 5) { x, y in x < 3 ? Scores.rice : y < 2 ? FoodList.unknownFood : Scores.background }
        let read = try FoodMask(png: try mask.png(), photoWidth: 28)
        #expect(read.size == mask.size && read.classes == mask.classes && read.scale == 4)
        #expect(throws: MealArtefactError.unreadable) { try FoodMask(png: Data([1, 2, 3]), photoWidth: 28) }
    }

    @Test func aMealWithNoCorrectionsAndNoRemoteRecordReadsBackSo() async throws {
        let meals = try MealDatabase()
        let draft = MealDraft(input: Captures.input(), estimate: Estimates.make([(Scores.rice, 200)]), corrections: [], remote: nil)
        try meals.insert(draft)

        let meal = try #require(try await meals.store.meal(draft.id))
        #expect(meal.estimate == draft.estimate && meal.corrections.isEmpty && meal.remote == nil)
        #expect(meal.estimate.confidence == nil && meal.estimate.order == .default)
    }

    @Test func absentValuesAreNullAndNeverZero() throws {
        let meals = try MealDatabase()
        var draft = MealDrafts.draft()
        draft.estimate.path = .oneView
        draft.estimate.tilt = TiltDeviations(top: 2, oblique: nil)
        draft.estimate.stereoPoints = nil
        draft.estimate.depthScaleFactor = nil
        draft.estimate.surface = SurfaceFacts(kind: .resting, source: "reconstruction", residual: nil)
        draft.remote?.inputTokens = nil
        draft.remote?.answer = nil
        try meals.insert(draft)

        let meal = try #require(try meals.row("meal", draft.id))
        for column in ["tilt_deviation_oblique", "stereo_points", "depth_scale_factor", "surface_residual", "degraded"] {
            #expect(meal[column] as DatabaseValue == .null, "\(column)")
        }
        let unknown = try #require(try meals.row("meal_food", draft.id, where: "number = 3"))
        #expect(unknown["food"] as DatabaseValue == .null && unknown["volume"] as Double == 50)
        for column in ["mass", "carbohydrate", "protein", "fat", "fibre", "energy", "density", "composition", "note"] {
            #expect(unknown[column] as DatabaseValue == .null, "\(column)")
        }
        let own = try #require(try meals.row("meal_food_method", draft.id, where: "number = 1 AND method = 'own'"))
        #expect(own["status"] as DatabaseValue == .null && own["device_verified"] as DatabaseValue == .null && own["factor"] as Double == 1)
        let remote = try #require(try meals.row("meal_remote", draft.id))
        #expect(remote["input_tokens"] as DatabaseValue == .null && remote["answer"] as DatabaseValue == .null)
        #expect(remote["reason"] as DatabaseValue == .null && remote["output_tokens"] as Int == 210)
    }

    // MARK: One transaction, and the cascade

    @Test func aFailedTransactionLeavesNoRowInAnyTable() throws {
        let meals = try MealDatabase()
        let draft = MealDrafts.draft()
        #expect(throws: Refused.self) {
            try meals.write { db in
                try meals.store.insert(draft, event: draft.id, db)
                throw Refused()
            }
        }
        #expect(try meals.counts().values.allSatisfy { $0 == 0 })
    }

    @Test func deletingTheEventLeavesNoRowInAnyOfTheEightTables() throws {
        let meals = try MealDatabase()
        let draft = MealDrafts.draft()
        try meals.insert(draft)
        // Every table holds a row of the meal, so each one's emptying shows its cascade.
        #expect(try meals.counts().values.allSatisfy { $0 > 0 })

        try meals.write { try $0.execute(sql: "DELETE FROM event WHERE id = ?", arguments: [draft.id.uuidString]) }

        #expect(try meals.counts().values.allSatisfy { $0 == 0 })
    }

    @Test func eachTablesEventIsFirstInItsKeyAndItsCascadeUsesAnIndex() throws {
        let meals = try MealDatabase()
        #expect(EstimationSchema.tables.count == 8)
        for table in EstimationSchema.tables {
            let (columns, keys, plan) = try meals.read { db in
                (
                    try Row.fetchAll(db, sql: "PRAGMA table_info(\(table))"),
                    try Row.fetchAll(db, sql: "PRAGMA foreign_key_list(\(table))"),
                    try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN SELECT 1 FROM \(table) WHERE event = ?", arguments: ["x"])
                )
            }
            let event = try #require(columns.first { $0["name"] as String == "event" }, "\(table)")
            #expect(event["pk"] as Int == 1, "\(table)")
            #expect(keys.count == 1, "\(table)")
            let key = try #require(keys.first, "\(table)")
            let names = [key["table"], key["from"], key["to"], key["on_delete"]] as [String]
            #expect(names == ["event", "event", "id", "CASCADE"], "\(table)")
            let details = plan.map { $0["detail"] as String }
            #expect(details.contains { $0.contains("USING INDEX") || $0.contains("USING PRIMARY KEY") || $0.contains("USING COVERING INDEX") }, "\(table): \(details)")
        }
    }

    /// No statement in the module changes a row of the meal as estimated (8.6), and corrections are
    /// only ever added (10.1).
    @Test func theModuleHasNoStatementThatChangesTheEstimateOrACorrection() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/Estimation").standardized
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?.allObjects as? [URL])
        let text = try files.filter { $0.pathExtension == "swift" }.map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
        #expect(text.contains("CREATE TABLE meal_correction"))

        let tables = "meal|meal_model|meal_factor|meal_food|meal_food_method|meal_food_other|meal_remote|meal_correction"
        let changes = try Regex("(?i)\\bUPDATE\\s+(OR\\s+\\w+\\s+)?(\(tables))\\b")
        let deletes = try Regex("(?i)\\bDELETE\\s+FROM\\s+meal_correction\\b")
        let replaces = try Regex("\\bREPLACE\\s+INTO\\b|\\bOR\\s+REPLACE\\b|\\bDO\\s+UPDATE\\b")
        #expect(text.firstMatch(of: changes) == nil)
        #expect(text.firstMatch(of: deletes) == nil)
        #expect(text.firstMatch(of: replaces) == nil)
    }

    // MARK: The event's summary

    @Test func insertWritesTheEventAtTheTopDownPhotosTimeWithItsSummary() throws {
        let meals = try MealDatabase()
        let draft = MealDraft(
            input: Captures.input(), estimate: MealDrafts.estimate(), corrections: [Estimates.user(.remove(row: 3))], remote: nil
        )
        try meals.insert(draft)

        let event = try #require(try meals.event(draft.id))
        let state = MealState(estimate: draft.estimate, corrections: draft.corrections, database: Estimates.database)
        #expect(event.type == .meal && event.time == draft.input.top.takenAt)
        #expect(event.value == state.totals.carbohydrate && event.value == draft.estimate.totals.carbohydrate)
        #expect(event.detail["plate_g"] == .number(try #require(state.totals.mass)))
        #expect(event.detail["foods"] == .array([.string("White rice"), .string("Chicken")]))
        #expect(event.detail["corrected"] == .bool(true))
        #expect(event.detail["tag"] == nil)
        #expect(event.detail["tier"] == .string("moderate"))
    }

    @Test func aMealWithNoTotalHasANullValueAndNoPlateMass() throws {
        let meals = try MealDatabase()
        let draft = MealDraft(input: Captures.input(), estimate: Estimates.make([(Scores.unknown, 50)]), corrections: [], remote: nil)
        try meals.insert(draft)

        let event = try #require(try meals.event(draft.id))
        #expect(event.value == nil)
        #expect(event.detail["plate_g"] == nil && event.detail["tier"] == nil && event.detail["tag"] == nil)
        #expect(event.detail["foods"] == .array([.string("Unknown food")]) && event.detail["corrected"] == .bool(false))
    }

    @Test func appendWritesTheCorrectionAndTheNewSummaryAndKeepsOtherKeys() async throws {
        let meals = try MealDatabase()
        let draft = MealDraft(input: Captures.input(), estimate: MealDrafts.estimate(), corrections: [], remote: nil)
        try meals.insert(draft)
        try meals.write { db in
            var event = try #require(try meals.log.event(draft.id, in: db))
            event.detail["weighed_g"] = .number(310)
            try meals.log.update(event, in: db)
        }
        let answer = RemoteAnswer(
            foods: [RemoteFood(number: 1, name: "Basmati rice", closest: "white_rice", grams: 150, carbohydrate: 42, outline: nil)], added: []
        )
        let corrections = [
            Estimates.model(RemoteApplication(way: .whole, tag: "sonnet5.5", answer: answer)), Estimates.user(.portion(.half)),
        ]

        for correction in corrections {
            try await meals.store.append(correction, to: draft.id)
        }

        let meal = try #require(try await meals.store.meal(draft.id))
        #expect(meal.corrections == corrections && meal.estimate == MealDrafts.stored(draft.estimate))
        let state = MealState(estimate: draft.estimate, corrections: corrections, database: Estimates.database)
        let event = try #require(try meals.event(draft.id))
        #expect(event.value == state.totals.carbohydrate && event.value != draft.estimate.totals.carbohydrate)
        #expect(event.detail["plate_g"] == .number(try #require(state.totals.mass)))
        #expect(event.detail["foods"] == .array([.string("Basmati rice"), .string("Chicken"), .string("Unknown food")]))
        #expect(event.detail["corrected"] == .bool(true) && event.detail["tag"] == .string("sonnet5.5"))
        #expect(event.detail["weighed_g"] == .number(310))
        #expect(event.time == draft.input.top.takenAt)
    }

    @Test func appendingToAMealThatIsNotStoredThrows() async throws {
        let meals = try MealDatabase()
        await #expect(throws: MealStoreError.notFound) {
            try await meals.store.append(Estimates.user(.portion(.half)), to: UUID())
        }
        #expect(try meals.counts().values.allSatisfy { $0 == 0 })
    }

    @Test func aCorrectionWhoseWriteFailsLeavesTheStoredMealAsItWas() async throws {
        let meals = try MealDatabase()
        let draft = MealDrafts.draft()
        try meals.insert(draft)
        let before = (try await meals.store.meal(draft.id), try meals.event(draft.id))
        // The correction's row is written before the summary; refusing the summary shows both go.
        try meals.write { db in
            try db.execute(sql: "CREATE TEMP TRIGGER refuse BEFORE UPDATE ON event BEGIN SELECT RAISE(ABORT, 'refused'); END")
        }

        await #expect(throws: DatabaseError.self) {
            try await meals.store.append(Estimates.user(.remove(row: 1)), to: draft.id)
        }

        #expect(try await meals.store.meal(draft.id) == before.0)
        #expect(try meals.event(draft.id) == before.1)
    }

    // MARK: Observation

    @Test func observeGivesTheMealAndThenTheMealWithAnAppendedCorrection() async throws {
        let meals = try MealDatabase()
        let draft = MealDrafts.draft(corrections: [])
        try meals.insert(draft)
        var meal = meals.store.observe(draft.id).makeAsyncIterator()

        let first = try #require(await meal.next())
        #expect(first?.corrections.isEmpty == true && first?.estimate == MealDrafts.stored(draft.estimate))

        let correction = Estimates.user(.amount(row: 1, grams: 80))
        try await meals.store.append(correction, to: draft.id)
        let second = try #require(await meal.next())
        #expect(second?.corrections == [correction])
    }

    @Test func observingAMealThatIsNotStoredGivesNil() async throws {
        let meals = try MealDatabase()
        var meal = meals.store.observe(UUID()).makeAsyncIterator()
        let first = try #require(await meal.next())
        #expect(first == nil)
    }

    // MARK: The editor on meal detail

    @MainActor @Test func theEditorWritesACorrectionBeforeItChangesItsState() async throws {
        let meals = try MealDatabase()
        let draft = MealDrafts.draft(corrections: [])
        try meals.insert(draft)
        let meal = try #require(try await meals.store.meal(draft.id))
        let editor = MealEditor(meal: meal, id: draft.id, store: meals.store)
        let correction = Estimates.user(.remove(row: 1))

        try await editor.append(correction)

        #expect(editor.corrections == [correction] && MealStateTests.row(editor.state, 1).removed)
        #expect(try await meals.store.meal(draft.id)?.corrections == [correction])
    }

    @MainActor @Test func aWriteThatFailsLeavesTheEditorAsItWas() async throws {
        let meals = try MealDatabase()
        let draft = MealDrafts.draft(corrections: [])
        try meals.insert(draft)
        let meal = try #require(try await meals.store.meal(draft.id))
        let editor = MealEditor(meal: meal, id: draft.id, store: meals.store)
        try meals.write { db in
            try db.execute(sql: "CREATE TEMP TRIGGER refuse BEFORE INSERT ON meal_correction BEGIN SELECT RAISE(ABORT, 'refused'); END")
        }

        await #expect(throws: DatabaseError.self) {
            try await editor.append(Estimates.user(.remove(row: 1)))
        }

        #expect(editor.corrections.isEmpty && !MealStateTests.row(editor.state, 1).removed)
    }
}
