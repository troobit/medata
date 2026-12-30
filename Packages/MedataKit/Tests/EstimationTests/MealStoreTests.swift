import Foundation
import GRDB
import Platform
import Records
import Testing
@testable import Estimation

/// The meal tables and `MealStore` (estimation 8.2, 8.6 to 8.8, 10.1, 11.3, 11.5, 12.9; estimation design, Data Models).
struct MealStoreTests {
    private let database: MealDatabase
    private let estimate: Estimate

    init() throws {
        database = try MealDatabase()
        estimate = TestMeal.fullEstimate(in: database.foods)
    }

    private var store: MealStore { database.store }

    /// Rice set to pasta from the shortlist, milk removed, and the whole answer of a remote model.
    private static let corrections = [
        Correction(at: TestMeal.takenAt + 1, author: .model(identifier: "claude-sonnet-5-5"), change: .remote(RemoteApplication(
            way: .whole, tag: "sonnet5.5", foods: [RemoteFood(number: 3, name: "Dal", closest: "lentils", grams: 120, carbohydrate: 20.5)],
            added: [RemoteFood(number: nil, name: "Naan", closest: nil, grams: 80, carbohydrate: 40, outline: [
                PixelPoint(x: 0.1, y: 0.1), PixelPoint(x: 0.3, y: 0.1), PixelPoint(x: 0.2, y: 0.3),
            ])]
        ))),
        Correction(at: TestMeal.takenAt + 5, change: .food(row: 1, to: .listed("pasta"), from: .shortlist(position: 2, heading: .suggested))),
        Correction(at: TestMeal.takenAt + 6, change: .remove(row: 2)),
        Correction(at: TestMeal.takenAt + 7, change: .portion(.half)),
    ]

    private func draft(_ corrections: [Correction] = [], remote: RemoteRecord? = nil, estimate: Estimate? = nil) -> MealDraft {
        MealDraft(estimate: estimate ?? self.estimate, input: TestMeal.input(), corrections: corrections, remote: remote)
    }

    // MARK: Schema

    @Test func theEightTablesEachBelongToAnEventByACascadeWithEventFirstInThePrimaryKey() throws {
        #expect(EstimationSchema.tables.count == 8)
        for table in EstimationSchema.tables {
            let owners = try database.read { db in
                try Row.fetchAll(db, sql: "SELECT * FROM pragma_foreign_key_list('\(table)')").map { row in
                    "\(row["from"] as String) → \(row["table"] as String).\(row["to"] as String) \(row["on_delete"] as String)"
                }
            }
            #expect(owners == ["event → event.id CASCADE"], "\(table)")
            let first = try database.read { try String.fetchOne($0, sql: "SELECT name FROM pragma_table_info('\(table)') WHERE pk = 1") }
            #expect(first == "event", "\(table)")
        }
    }

    @Test func theCascadeOnEachTableIsAnIndexLookup() throws {
        for table in EstimationSchema.tables {
            let plan = try database.read { db in
                try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN DELETE FROM \(table) WHERE event = ?", arguments: ["x"]).map { $0["detail"] as String }
            }
            #expect(plan.count == 1 && plan[0].hasPrefix("SEARCH") && plan[0].contains("INDEX"), "\(table): \(plan)")
        }
    }

    // MARK: Insert and read

    @Test func aMealReadsBackEqualWithItsCorrectionsAndRemoteRecord() throws {
        let draft = draft(Self.corrections, remote: TestMeal.remoteRecord())
        try database.record(draft)

        let meal = try #require(try store.meal(draft.input.attempt))
        #expect(meal.id == draft.input.attempt)
        #expect(meal.estimate == TestMeal.withoutMasks(estimate))
        #expect(meal.corrections == Self.corrections)
        #expect(meal.remote == TestMeal.remoteRecord())
        #expect(try store.meal(UUID()) == nil)
    }

    @Test func theMasksAreReadFromTheMealsFiles() throws {
        var estimate = estimate
        estimate.path = .twoView
        estimate.oblique = FoodMask(
            size: PixelSize(width: 2, height: 2), photo: estimate.photoSize,
            classes: [0, FoodList.background, FoodList.background, FoodList["milk"]].map { UInt8($0) }
        )
        let draft = draft(estimate: estimate)
        try database.record(draft)
        try database.artefacts.write(try MealArtefacts.png(of: estimate.top), meal: draft.input.attempt, name: MealArtefacts.topMask)
        try database.artefacts.write(try MealArtefacts.png(of: try #require(estimate.oblique)), meal: draft.input.attempt, name: MealArtefacts.obliqueMask)

        #expect(try store.meal(draft.input.attempt)?.estimate == estimate)
    }

    @Test func anAbsentValueIsStoredAsNullAndNeverZero() throws {
        var estimate = estimate
        estimate.confidence = nil
        estimate.tier = nil
        estimate.tierBound = nil
        estimate.surface = nil
        estimate.chosenMethod = nil
        let draft = draft(estimate: estimate)
        try database.record(draft)

        let (meal, unknown, own) = try database.read { db in
            (
                try #require(try Row.fetchOne(db, sql: "SELECT * FROM meal")),
                try #require(try Row.fetchOne(db, sql: "SELECT * FROM meal_food WHERE number = 3")),
                try #require(try Row.fetchOne(db, sql: "SELECT * FROM meal_food_method WHERE number = 1 AND method = 'own'"))
            )
        }
        for column in [
            "chosen_method", "confidence", "tier", "tier_bound", "tilt_deviation_oblique", "surface_kind", "surface_source",
            "surface_residual", "stereo_points", "degraded",
        ] {
            #expect(meal[column] == nil, "\(column)")
        }
        for column in ["food", "mass", "carbohydrate", "protein", "fat", "fibre", "energy", "density", "composition", "note"] {
            #expect(unknown[column] == nil, "\(column)")
        }
        #expect(unknown["volume"] == 90.0)
        #expect(own["volume"] == nil && own["status"] == nil && own["device_verified"] == nil)
        #expect(try database.count("meal_remote") == 0)
        #expect(try store.meal(draft.input.attempt)?.estimate == TestMeal.withoutMasks(estimate))
    }

    @Test func aRemoteRecordWithNothingAppliedKeepsItsAbsentValues() throws {
        var record = TestMeal.remoteRecord(applied: nil)
        record.outcome = .rateLimited
        record.answer = nil
        record.inputTokens = nil
        record.outputTokens = nil
        let draft = draft(remote: record)
        try database.record(draft)

        let row = try database.read { try #require(try Row.fetchOne($0, sql: "SELECT * FROM meal_remote")) }
        for column in ["input_tokens", "output_tokens", "answer", "applied", "way", "reason"] {
            #expect(row[column] == nil, "\(column)")
        }
        #expect(row["outcome"] == "rate_limited")
        #expect(try store.meal(draft.input.attempt)?.remote == record)
    }

    @Test func identitiesAreStoredAsTextAndACorrectionKeepsItsKindRowAndAuthor() throws {
        let draft = draft(Self.corrections)
        try database.record(draft)

        let rows = try database.read { try Row.fetchAll($0, sql: "SELECT * FROM meal_correction ORDER BY sequence") }
        #expect(rows.map { $0["event"] as String } == Array(repeating: draft.input.attempt.uuidString, count: 4))
        #expect(rows.map { $0["id"] as String } == Self.corrections.map(\.id.uuidString))
        #expect(rows.map { $0["kind"] as String } == ["remote", "food", "remove", "portion"])
        #expect(rows.map { $0["row"] as Int? } == [nil, 1, 2, nil])
        #expect(rows.map { $0["author"] as String } == ["claude-sonnet-5-5", "user", "user", "user"])
        #expect(rows.map { $0["at"] as Int64 } == Self.corrections.map(\.at.milliseconds))
    }

    // MARK: All or nothing

    @Test func aFailedTransactionLeavesNoRowInAnyTable() throws {
        struct Failed: Error {}
        let draft = draft(Self.corrections, remote: TestMeal.remoteRecord())
        #expect(throws: Failed.self) {
            try database.write { db in
                try store.insert(draft, event: draft.input.attempt, db)
                throw Failed()
            }
        }
        for table in EstimationSchema.tables + ["event"] {
            #expect(try database.count(table) == 0, "\(table)")
        }
    }

    @Test func deletingTheEventLeavesNoRowInAnyOfTheEightTables() throws {
        let draft = draft(Self.corrections, remote: TestMeal.remoteRecord())
        try database.record(draft)
        let kept = self.draft()
        try database.record(kept)
        for table in EstimationSchema.tables {
            #expect(try database.count(table) > 0, "\(table)")
        }

        let seq = try #require(try database.event(draft.input.attempt)).seq
        #expect(try database.write { try database.log.delete(.rows(events: [seq], readings: []), in: $0) } == 1)

        let key = draft.input.attempt.uuidString
        for table in EstimationSchema.tables {
            let rows = try database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM \(table) WHERE event = ?", arguments: [key]) }
            #expect(rows == 0, "\(table)")
        }
        #expect(try store.meal(draft.input.attempt) == nil)
        #expect(try store.meal(kept.input.attempt) != nil)
    }

    /// 8.6 and 10.1: the module holds no statement that could change what was estimated, or a
    /// correction once made.
    @Test func theModulesSQLUpdatesNoMealTableAndOnlyInsertsCorrections() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/Estimation")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        #expect(files.contains { $0.lastPathComponent == "MealStore.swift" })
        let statement = /(?i)\b(UPDATE|REPLACE\s+INTO|INSERT\s+OR\s+\w+\s+INTO|DELETE\s+FROM)\s+(\w+)/
        var found: [String] = []
        for file in files {
            for match in try String(contentsOf: file, encoding: .utf8).matches(of: statement) {
                found.append("\(file.lastPathComponent): \(match.0)")
                #expect(!EstimationSchema.tables.contains(String(match.2).lowercased()), "\(file.lastPathComponent): \(match.0)")
            }
        }
        // Nothing in the module deletes either: a meal goes only with its event.
        #expect(found.isEmpty, "\(found)")
    }

    // MARK: The event's summary

    @Test func insertWritesTheMealEventWithItsSummary() throws {
        let draft = draft()
        try database.record(draft)

        let event = try #require(try database.event(draft.input.attempt))
        let state = MealState(estimate: estimate, database: database.foods)
        let totals = state.totals
        #expect(event.type == .meal)
        #expect(event.time == TestMeal.takenAt)
        #expect(event.value == totals.carbohydrate?.rounded())
        #expect(event.value != nil && event.value != totals.carbohydrate)
        #expect(event.detail["plate_g"] == .number(try #require(totals.plateMass).rounded()))
        #expect(event.detail["foods"] == .array([.string("White rice"), .string("Milk"), .string("Unknown food")].map { $0 }))
        #expect(event.detail["corrected"] == .bool(false))
        #expect(event.detail["tag"] == nil)
        #expect(event.detail["tier"] == .string("Moderate"))
    }

    @Test func theSummaryIsOfTheMealAfterTheReviewsCorrections() throws {
        let draft = draft(Self.corrections)
        try database.record(draft)

        let event = try #require(try database.event(draft.input.attempt))
        let state = MealState(estimate: estimate, corrections: Self.corrections, database: database.foods)
        #expect(event.value == state.totals.carbohydrate?.rounded())
        #expect(event.detail["plate_g"] == .number(try #require(state.totals.plateMass).rounded()))
        // Milk is removed, so it is outside the totals and the names.
        #expect(event.detail["foods"] == .array([.string("Pasta"), .string("Dal"), .string("Naan")]))
        #expect(event.detail["corrected"] == .bool(true))
        #expect(event.detail["tag"] == .string("sonnet5.5"))
    }

    @Test func aMealWithNoTotalHasANullValueAndNoPlateMassOrTier() throws {
        var estimate = TestMeal.estimate([TestMeal.food(1, nil, volume: 90, in: database.foods)], in: database.foods)
        estimate.tier = nil
        let draft = draft(estimate: estimate)
        try database.record(draft)

        let event = try #require(try database.event(draft.input.attempt))
        #expect(event.value == nil)
        #expect(event.detail["plate_g"] == nil)
        #expect(event.detail["tier"] == nil)
        #expect(event.detail["foods"] == .array([.string("Unknown food")]))
        #expect(try database.read { try Row.fetchOne($0, sql: "SELECT value FROM event")?["value"] == nil })
    }

    // MARK: Append

    @Test func appendAddsTheCorrectionAndBringsTheSummaryUpToDate() throws {
        let draft = draft([Self.corrections[0]])
        try database.record(draft)
        let before = try #require(try database.event(draft.input.attempt))

        for correction in Self.corrections.dropFirst() {
            try store.append([correction], to: draft.input.attempt)
        }

        let meal = try #require(try store.meal(draft.input.attempt))
        #expect(meal.corrections == Self.corrections)
        #expect(meal.estimate == TestMeal.withoutMasks(estimate))
        let event = try #require(try database.event(draft.input.attempt))
        let state = MealState(estimate: estimate, corrections: Self.corrections, database: database.foods)
        #expect(event.value == state.totals.carbohydrate?.rounded())
        #expect(event.value != before.value)
        #expect(event.detail["foods"] == .array([.string("Pasta"), .string("Dal"), .string("Naan")]))
        #expect(event.detail["corrected"] == .bool(true))
        #expect(before.detail["corrected"] == .bool(false))
        #expect(event.time == before.time)
    }

    @Test func aChangeThenItsOppositeLeavesTheSummaryAsItWas() throws {
        let draft = draft()
        try database.record(draft)
        let before = try #require(try database.event(draft.input.attempt))

        try store.append([Correction(change: .remove(row: 1))], to: draft.input.attempt)
        #expect(try database.event(draft.input.attempt) != before)
        try store.append([Correction(change: .restore(row: 1))], to: draft.input.attempt)

        #expect(try database.event(draft.input.attempt) == before)
    }

    @Test func appendKeepsTheKeysAnotherModuleWroteOnTheEvent() throws {
        let draft = draft()
        try database.record(draft)
        try database.write { db in
            var event = try #require(try database.log.event(draft.input.attempt, in: db))
            event.detail["dose"] = .string("theirs")
            try database.log.update(event, in: db)
        }

        try store.append([Correction(change: .portion(.half))], to: draft.input.attempt)

        #expect(try database.event(draft.input.attempt)?.detail["dose"] == .string("theirs"))
    }

    @Test func aCorrectionsWriteThatFailsLeavesTheStoredMealAsItWas() throws {
        let draft = draft([Self.corrections[0]])
        try database.record(draft)
        let (meal, event) = (try store.meal(draft.input.attempt), try database.event(draft.input.attempt))
        // The correction's row is written before the summary, which this refuses.
        try database.storage.database.writeWithoutTransaction { db in
            try db.execute(sql: "CREATE TEMP TRIGGER refuse BEFORE UPDATE ON event BEGIN SELECT RAISE(ABORT, 'refused'); END")
        }

        #expect(throws: DatabaseError.self) {
            try store.append([Self.corrections[1]], to: draft.input.attempt)
        }

        #expect(try store.meal(draft.input.attempt) == meal)
        #expect(try database.event(draft.input.attempt) == event)
        #expect(try database.count("meal_correction") == 1)
    }

    @Test func severalCorrectionsAreWrittenTogetherOrNotAtAll() throws {
        let draft = draft()
        try database.record(draft)
        let event = try database.event(draft.input.attempt)
        let first = Correction(at: TestMeal.takenAt, change: .remove(row: 1))
        // A correction's `id` is unique, so the second is refused.
        #expect(throws: DatabaseError.self) {
            try store.append([first, Correction(id: first.id, at: TestMeal.takenAt, change: .remove(row: 2))], to: draft.input.attempt)
        }
        #expect(try database.count("meal_correction") == 0)
        #expect(try database.event(draft.input.attempt) == event)

        let both = [first, Correction(at: TestMeal.takenAt, change: .remove(row: 2))]
        try store.append(both, to: draft.input.attempt)
        #expect(try store.meal(draft.input.attempt)?.corrections == both)
        #expect(try database.event(draft.input.attempt)?.detail["foods"] != event?.detail["foods"])
    }

    @Test func splitAndMergeAreStoredWithNoRowAndTheEventNamesAFoodOnce() throws {
        let foods = [1, 2].map { TestMeal.food($0, "white_rice", volume: 100, in: database.foods) }
        let draft = draft(estimate: TestMeal.estimate(foods, in: database.foods))
        try database.record(draft)
        #expect(try database.event(draft.input.attempt)?.detail["foods"] == .array([.string("White rice")]))

        let changes = [Change.split(rows: [1, 2]), .merge(rows: [1, 2])]
        for change in changes {
            try store.append([Correction(change: change)], to: draft.input.attempt)
            let event = try #require(try database.event(draft.input.attempt))
            #expect(event.detail["foods"] == .array([.string("White rice")]))
            #expect(event.detail["corrected"] == .bool(false))
        }
        #expect(try store.meal(draft.input.attempt)?.corrections.map(\.change) == changes)
        let rows = try database.read { try Row.fetchAll($0, sql: "SELECT * FROM meal_correction ORDER BY sequence") }
        #expect(rows.map { $0["kind"] as String } == ["split", "merge"])
        #expect(rows.map { $0["row"] as Int? } == [nil, nil])
    }

    @Test func appendToAMealThatIsNotStoredThrows() throws {
        #expect(throws: MealStoreError.notFound) {
            try store.append([Self.corrections[1]], to: UUID())
        }
        #expect(try database.count("meal_correction") == 0)
    }

    // MARK: Observation

    @Test func observeYieldsTheMealThenTheMealWithEachCorrectionThenNothingOnceDeleted() async throws {
        let draft = draft()
        try database.record(draft)
        var meals = store.observe(draft.input.attempt).makeAsyncIterator()
        #expect(await meals.next()??.corrections == [])

        try store.append([Self.corrections[1]], to: draft.input.attempt)
        #expect(await meals.next()??.corrections == [Self.corrections[1]])

        let seq = try #require(try database.event(draft.input.attempt)).seq
        _ = try database.write { try database.log.delete(.rows(events: [seq], readings: []), in: $0) }
        #expect(try #require(await meals.next()) == nil)
    }

    // MARK: Meal detail's editor

    @Test @MainActor func theEditorOnARecordedMealWritesEachCorrectionBeforeItChangesItsState() throws {
        let draft = draft()
        try database.record(draft)
        let meal = try #require(try store.meal(draft.input.attempt))
        let editor = MealEditor(meal: meal, store: store, database: database.foods)

        try editor.apply([Self.corrections[2]])
        #expect(editor.state.rows[1].removed)
        #expect(try store.meal(meal.id)?.corrections == [Self.corrections[2]])

        try database.storage.database.writeWithoutTransaction { db in
            try db.execute(sql: "CREATE TEMP TRIGGER refuse BEFORE UPDATE ON event BEGIN SELECT RAISE(ABORT, 'refused'); END")
        }
        let state = editor.state
        #expect(throws: DatabaseError.self) {
            try editor.apply([Self.corrections[3]])
        }
        #expect(editor.state == state)
        #expect(editor.corrections == [Self.corrections[2]])
    }

    @Test @MainActor func theEditorWritesTheCorrectionsOfOneActionInOneCall() async throws {
        let draft = draft()
        try database.record(draft)
        let meal = try #require(try store.meal(draft.input.attempt))
        let editor = MealEditor(meal: meal, store: store, database: database.foods)
        var meals = store.observe(meal.id).makeAsyncIterator()
        _ = await meals.next()

        try editor.apply(Array(Self.corrections[2...3]))
        // The first change seen holds both.
        #expect(await meals.next()??.corrections == Array(Self.corrections[2...3]))
        #expect(editor.state == MealState(estimate: meal.estimate, corrections: editor.corrections, database: database.foods))
        #expect(editor.state(with: [.remove(row: 1), .remove(row: 3)]).totals == Totals())
        #expect(editor.corrections.count == 2)
    }

    @Test @MainActor func anEditorTakesACorrectionMadeByAnotherAndPassesOverAValueReadBeforeItsOwn() throws {
        let draft = draft()
        try database.record(draft)
        let meal = try #require(try store.meal(draft.input.attempt))
        let (here, there) = (MealEditor(meal: meal, store: store, database: database.foods), MealEditor(meal: meal, store: store, database: database.foods))

        try there.apply([Self.corrections[2]])
        here.take(try #require(try store.meal(meal.id)))
        #expect(here.state.rows[1].removed)
        #expect(here.state == there.state)

        // Its own write followed by a value read before it: the newer state stands.
        let before = try #require(try store.meal(meal.id))
        try here.apply([Self.corrections[3]])
        let state = here.state
        here.take(before)
        #expect(here.state == state)
    }
}
