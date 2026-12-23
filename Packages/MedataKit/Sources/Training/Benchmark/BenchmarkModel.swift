import Estimation
import Foundation
import GRDB
import Platform

/// What the Benchmark page shows (section 14): the figures of `benchmark` and `tierBenchmark` over
/// what the phone holds, the meals they rest on, and the weighed records they do not.
public struct BenchmarkReport: Sendable, Equatable {
    public let figures: [BenchmarkFigures]
    public let tiers: [TierFigures]
    /// Each scored meal once, by its chosen method, newest first (14.6).
    public let meals: [ScoredMeal]
    /// The meals with a complete weighed record, scored or not (14.7).
    public let complete: Int
    /// Of `complete`, those on the fit side of the calibration split, which are not scored (7.6).
    public let fit: Int
    /// The meals with a partial weighed record, which are not scored (14.9).
    public let partial: Int
}

/// Keeps the Benchmark page's figures in step with the weighed records, the meals and the
/// estimation log (14.8). It reads and works out off the main actor.
public struct BenchmarkModel: Sendable {
    private let storage: Storage
    private let weighed: WeighedStore
    private let entries: EstimationLogStore

    /// A meal with a complete weighed record.
    private struct Weighed {
        let record: WeighedRecord
        let time: Date
        let estimate: Estimate
    }

    public init(storage: Storage) {
        self.storage = storage
        weighed = WeighedStore(storage: storage)
        entries = EstimationLogStore(storage: storage)
    }

    /// The report now and after each change.
    public func observe() -> some AsyncSequence<BenchmarkReport, any Error> & Sendable {
        // The tables are named, not taken from what is read, so a fetch never holds up a write: a
        // correction in the meal detail this page pushes is written on the main actor.
        ValueObservation.tracking(regions: ["weighed_record", "meal", "estimation_log"].map { Table($0) }) { [weighed, entries] db in
            let records = try weighed.records(in: db)
            let meals = try records.filter(\.isComplete).compactMap { record -> Weighed? in
                guard let estimate = try MealStore.estimate(record.meal, in: db),
                      let time = try Int64.fetchOne(db, sql: "SELECT time FROM event WHERE id = ?", arguments: [record.meal.uuidString])
                else { return nil }
                return Weighed(record: record, time: Date(milliseconds: time), estimate: estimate)
            }
            return (records, meals, try entries.outcomes(in: db))
        }
        .map(Self.report)
        .removeDuplicates().values(in: storage.database)
    }

    private static func report(records: [WeighedRecord], meals: [Weighed], attempts: [AttemptOutcome]) -> BenchmarkReport {
        let scored = meals.sorted { $0.time > $1.time }.flatMap { meal in
            ScoredMeal.rows(attempt: meal.record.meal, time: meal.time, estimate: meal.estimate, weighed: meal.record)
        }
        let complete = records.filter(\.isComplete)
        return BenchmarkReport(
            figures: benchmark(meals: scored, attempts: attempts), tiers: tierBenchmark(meals: scored), meals: scored.filter(\.isChosen),
            complete: complete.count, fit: complete.count { CalibrationSplit.side(attempt: $0.meal) == .fit },
            partial: records.count - complete.count
        )
    }
}
