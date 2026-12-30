import Foundation
import GRDB
import Platform
import Testing
@testable import Estimation
@testable import Training

/// `WeighedRecord`, `WeighedStore` and what training adds to the write behind `Record`
/// (training 9.5, 9.6, 13.2, 13.4 to 13.6; training design, Recording a meal).
struct WeighedRecordTests {
    private let database: TrainingDatabase
    private let meal = UUID()
    private let enteredAt = Date(timeIntervalSince1970: 1_800_000_500.125)

    init() throws {
        database = try TrainingDatabase()
    }

    private func record(_ weights: [(String, Int?)], at time: Date? = nil) -> WeighedRecord {
        WeighedRecord(meal: meal, enteredAt: time ?? enteredAt, weights: weights.map { (food: $0.0, grams: $0.1) }, database: TestFoods.database)
    }

    // MARK: the record

    @Test func eachWeighedFoodHasItsGramsAndItsCarbohydrateByTheDatabaseTheRecordNames() {
        let record = record([("white_rice", 150), ("chicken", 90), ("peas", nil), ("Trifle", 40)])
        #expect(record.databaseEdition == "edition-7")
        #expect(record.foods == [
            .init(food: "white_rice", grams: 150, carbohydrate: 45), .init(food: "chicken", grams: 90, carbohydrate: 0),
            .init(food: "peas", grams: nil, carbohydrate: nil), .init(food: "Trifle", grams: 40, carbohydrate: nil),
        ])
    }

    @Test func aRecordIsCompleteOnlyWhenEveryListedFoodHasGrams() {
        #expect(record([("white_rice", 150), ("peas", 60)]).isComplete)
        #expect(record([("white_rice", 150), ("peas", 60)]).carbohydrate == 51)
        #expect(!record([("white_rice", 150), ("peas", nil)]).isComplete)
        #expect(record([("white_rice", 150), ("peas", nil)]).carbohydrate == nil)
        #expect(!record([]).isComplete)
        // Every food is weighed, and one has no known carbohydrate: the meal's is not known either.
        #expect(record([("white_rice", 150), ("Trifle", 40)]).isComplete)
        #expect(record([("white_rice", 150), ("Trifle", 40)]).carbohydrate == nil)
    }

    // MARK: the store

    @Test func aSavedRecordIsReadBackAndASecondSaveReplacesIt() throws {
        try database.insertEvent(meal)
        #expect(try database.weighed.record(meal: meal) == nil)
        let first = record([("white_rice", 150), ("peas", nil)])
        try database.write { try database.weighed.save(first, in: $0) }
        #expect(try database.weighed.record(meal: meal) == first)
        #expect(try database.row("weighed_record")?["complete"] == false)

        let second = record([("white_rice", 152)], at: enteredAt + 60)
        try database.write { try database.weighed.save(second, in: $0) }
        #expect(try database.weighed.record(meal: meal) == second)
        #expect(try database.count("weighed_record") == 1)
        let row = try #require(try database.row("weighed_record"))
        #expect(row["meal"] == meal.uuidString && row["complete"] == true && row["database_edition"] == "edition-7")
        #expect(row["entered_at"] == Int64(1_800_000_560_125))
        #expect(row["foods"] == #"[{"carbohydrate":45.6,"food":"white_rice","grams":152}]"#)
    }

    @Test func aRecordOfNoStoredMealIsRefused() throws {
        #expect(throws: DatabaseError.self) {
            try database.write { try database.weighed.save(record([("white_rice", 150)]), in: $0) }
        }
        #expect(try database.count("weighed_record") == 0)
    }

    // MARK: with the meal's own write

    private func entry() -> EstimationLogEntry {
        let record = TestAttempt.record(meal)
        return EstimationLogEntry(attempt: record, remote: RemoteSummary(record), bundle: .pending)
    }

    private func extras(entry: EstimationLogEntry?, weighed: WeighedRecord?) -> @Sendable (Database) throws -> Void {
        MealExtras(storage: database.storage, log: database.training).writing(attempt: meal, entry: entry, weighed: weighed)
    }

    @Test func recordingAMealWritesTheWeighedRowAndTheAttemptsLogRowInItsTransaction() async throws {
        let weighed = record([("white_rice", 150), ("chips", 60)])
        try await database.recorder.recordMeal(TestAttempt.draft(meal), extras: extras(entry: entry(), weighed: weighed))

        #expect(try database.meals.meal(meal) != nil)
        #expect(try database.weighed.record(meal: meal) == weighed)
        let stored = try #require(try database.entries.entry(meal))
        #expect(stored.recorded && stored.bundle == .pending)
        #expect(try database.row("estimation_log")?["meal"] == meal.uuidString)
        #expect(database.lines.all.isEmpty)
    }

    @Test func aRowTheRecorderMadeFirstIsTiedToTheMealAndKeepsItsBundleState() async throws {
        var made = entry()
        made.bundle = .written
        try database.write { try database.entries.insert(made, in: $0) }
        #expect(try database.entries.entry(meal)?.recorded == false)

        // Developer mode has since been switched off, so there is no entry to insert.
        try await database.recorder.recordMeal(TestAttempt.draft(meal), extras: extras(entry: nil, weighed: nil))

        made.recorded = true
        #expect(try database.entries.entry(meal) == made)
        #expect(try database.row("estimation_log")?["meal"] == meal.uuidString)
        #expect(try database.count("weighed_record") == 0)
    }

    @Test func withNoEntryAndNoWeightsRecordingAddsNothing() async throws {
        try await database.recorder.recordMeal(TestAttempt.draft(meal), extras: extras(entry: nil, weighed: nil))
        #expect(try database.meals.meal(meal) != nil)
        #expect(try database.count("estimation_log") == 0 && database.count("weighed_record") == 0)
        #expect(database.lines.all.isEmpty)
    }

    /// The transaction throws after training has written its two rows.
    @Test func aTransactionThatThrowsLeavesNeitherRowNorMeal() async throws {
        struct Refused: Error {}
        let (database, writing) = (database, extras(entry: entry(), weighed: record([("white_rice", 150)])))
        await #expect(throws: Refused.self) {
            try await database.recorder.recordMeal(TestAttempt.draft(meal)) { db in
                try writing(db)
                for table in ["estimation_log", "weighed_record"] {
                    guard try Int.fetchOne(db, sql: "SELECT count(*) FROM \(table)") == 1 else { return }
                }
                throw Refused()
            }
        }
        for table in ["event", "meal", "estimation_log", "weighed_record"] {
            #expect(try database.count(table) == 0, "\(table)")
        }
    }

    /// The weights are the developer's own entry: where they cannot be stored nothing is, and `Record` can be tapped again.
    @Test func weightsThatCannotBeSavedFailTheWholeWrite() async throws {
        try database.refuseInserts(into: "weighed_record")
        let (database, writing) = (database, extras(entry: entry(), weighed: record([("white_rice", 150)])))
        await #expect(throws: DatabaseError.self) {
            try await database.recorder.recordMeal(TestAttempt.draft(meal), extras: writing)
        }
        for table in ["event", "meal", "estimation_log", "weighed_record"] {
            #expect(try database.count(table) == 0, "\(table)")
        }
    }

    /// 9.6: a log row that cannot be written is logged, and costs the user neither the meal nor the weights.
    @Test func aLogRowThatCannotBeWrittenLeavesTheMealRecorded() async throws {
        try database.refuseInserts(into: "estimation_log")
        let weighed = record([("white_rice", 150)])
        try await database.recorder.recordMeal(TestAttempt.draft(meal), extras: extras(entry: entry(), weighed: weighed))

        #expect(try database.meals.meal(meal) != nil)
        #expect(try database.weighed.record(meal: meal) == weighed)
        #expect(try database.count("estimation_log") == 0)
        #expect(database.lines.all == ["event=log_entry.failed id=\(meal.uuidString)"])
    }

    // MARK: afterwards

    @Test func aCorrectionToTheMealsGramsChangesNoWeighedRow() async throws {
        let weighed = record([("white_rice", 150), ("chips", nil)])
        try await database.recorder.recordMeal(TestAttempt.draft(meal), extras: extras(entry: entry(), weighed: weighed))
        let before = try database.row("weighed_record")

        try database.meals.append([Correction(at: enteredAt, change: .amount(row: 1, grams: 999))], to: meal)

        #expect(try database.meals.meal(meal)?.corrections.count == 1)
        #expect(try database.row("weighed_record") == before)
        #expect(try database.weighed.record(meal: meal) == weighed)
    }

    @Test func deletingTheMealsEventTakesItsThreeRowsAndNoOthers() async throws {
        let other = TestAttempt.record()
        try await database.recorder.recordMeal(TestAttempt.draft(meal), extras: extras(entry: entry(), weighed: record([("white_rice", 150)])))
        try database.write { db in
            try database.entries.insert(EstimationLogEntry(attempt: other, remote: nil, bundle: .written), in: db)
            for attempt in [meal, other.input.attempt] {
                try db.execute(sql: "INSERT INTO bundle VALUES (?, 1, 'x', 0)", arguments: [attempt.uuidString])
            }
        }

        try database.deleteEvent(meal)

        #expect(try database.count("weighed_record") == 0)
        #expect(try database.read { try String.fetchAll($0, sql: "SELECT attempt FROM estimation_log") } == [other.input.attempt.uuidString])
        #expect(try database.read { try String.fetchAll($0, sql: "SELECT attempt FROM bundle") } == [other.input.attempt.uuidString])
    }
}
