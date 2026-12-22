import Foundation
import GRDB
import Records
import Testing
@testable import Dosing

/// The one read behind a suggested dose (dosing 1.6, 5.7): what it loads and how far it reaches.
final class DoseContextLoaderTests {
    private let suite = "DoseContextLoaderTests-\(UUID())"
    private let settings: InsulinSettingsStore
    private let database: DosingDatabase
    private let glucose = StubGlucose()
    private let reference = at(13, offset: 330)

    init() throws {
        settings = InsulinSettingsStore(defaults: try #require(UserDefaults(suiteName: suite)))
        database = try DosingDatabase(zone: try #require(TimeZone(identifier: "Asia/Kolkata")))
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func load() throws -> DoseInputs {
        let loader = DoseContextLoader(log: database.log, sources: glucose.sources, settings: settings)
        return try database.read { try loader.load($0, reference: reference) }
    }

    /// Inserts one event at each end of a window and one a millisecond outside each, and gives the
    /// identities of the two inside, oldest first.
    private func insertAtTheEdges(_ type: EventType, _ window: ClosedRange<Double>, value: Double? = 5, kind: String? = nil) throws -> [UUID] {
        let (first, last) = (reference.adding(minutes: window.lowerBound), reference.adding(minutes: window.upperBound))
        try database.insert(type, at: first.adding(milliseconds: -1).instant, value: value, kind: kind)
        try database.insert(type, at: last.adding(milliseconds: 1).instant, value: value, kind: kind)
        return [
            try database.insert(type, at: first.instant, value: value, kind: kind).id,
            try database.insert(type, at: last.instant, value: value, kind: kind).id,
        ]
    }

    @Test func bolusesAreLoadedFrom405MinutesBeforeTo45After() throws {
        let inside = try insertAtTheEdges(.insulin, -405...45, kind: "bolus")

        #expect(try load().boluses.map(\.id) == inside)
    }

    @Test func mealsAndIntakesAreLoadedFrom405MinutesBeforeTo45After() throws {
        let meals = try insertAtTheEdges(.meal, -405...45)
        let intakes = try insertAtTheEdges(.intake, -405...45)

        let carbohydrate = try load().carbohydrate

        #expect(Set(carbohydrate.filter { $0.kind == .meal }.map(\.id)) == Set(meals))
        #expect(Set(carbohydrate.filter { $0.kind == .intake }.map(\.id)) == Set(intakes))
        #expect(carbohydrate.count == 4)
    }

    @Test(arguments: [1, 36, 72])
    func activitiesAreLoadedFrom360MinutesAndTheLookbackBeforeToTheReference(hours: Int) throws {
        try settings.set(\.lookback, to: hours)
        let inside = try insertAtTheEdges(.activity, Double(-360 - hours * 60)...0, kind: "run")

        #expect(try load().activities.map(\.id) == inside)
    }

    @Test func aBasalDoseIsNeverLoaded() throws {
        try database.insert(.insulin, at: reference.instant - 60, value: 15, kind: "basal")

        #expect(try load().boluses.isEmpty)
    }

    @Test func eachEventCarriesItsValuesAndItsStoredOffset() throws {
        let time = reference.adding(minutes: -30)
        let dose = try database.insert(.insulin, at: time.instant, value: 4, kind: "bolus")
        let meal = try database.insert(.meal, at: time.instant, value: 47)
        let run = try database.insert(.activity, at: time.instant, value: 30, kind: "run")

        let inputs = try load()

        #expect(time.utcOffsetMinutes == 330)
        #expect(inputs.boluses == [Bolus(id: dose.id, time: time, units: 4)])
        #expect(inputs.carbohydrate == [CarbohydrateEvent(id: meal.id, kind: .meal, time: time, grams: 47)])
        #expect(inputs.activities == [Activity(id: run.id, kind: .run, time: time)])
    }

    @Test func aMealWithNoValueLoadsWithAbsentGrams() throws {
        let meal = try database.insert(.meal, at: reference.instant - 60)

        #expect(try load().carbohydrate == [CarbohydrateEvent(id: meal.id, kind: .meal, time: reference.adding(minutes: -1), grams: nil)])
    }

    /// A kind this build does not know has no reduction, and does not stop the read.
    @Test func anActivityOfAnUnknownKindIsLeftOut() throws {
        try database.insert(.activity, at: reference.instant - 60, value: 30, kind: "sailing")

        #expect(try load().activities.isEmpty)
    }

    @Test func theSettingsTheReferenceAndItsGlucoseAreLoadedWithNoSubject() throws {
        try settings.set(\.target, to: Tenths(raw: 60))
        glucose.reading = reading(9.5, at: reference)

        let inputs = try load()

        #expect(inputs == DoseInputs(subject: nil, reference: reference, settings: DoseSettings(target: Tenths(raw: 60)), glucose: glucose.reading))
        #expect(glucose.asked == [reference.instant])
    }

    // MARK: 6.6

    /// Each read of events is answered from Records' index, and none scans the table, so a load
    /// does not grow with the events stored.
    @Test func eachReadOfEventsIsAnsweredFromTheStreamIndex() throws {
        let loader = DoseContextLoader(log: database.log, sources: glucose.sources, settings: settings)
        let reference = reference
        let plans = try database.read { db in
            var statements: [String] = []
            db.trace { event in
                if case .statement(let statement) = event { statements.append(statement.expandedSQL) }
            }
            _ = try loader.load(db, reference: reference)
            db.trace()
            return try statements.filter { $0.contains("FROM event") }.map { sql in
                try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN \(sql)").map { $0["detail"] as String }.joined(separator: "\n")
            }
        }

        #expect(!plans.isEmpty)
        for plan in plans {
            #expect(plan.contains("event_stream_time"), "\(plan)")
            #expect(!plan.contains("SCAN"), "\(plan)")
        }
    }
}
