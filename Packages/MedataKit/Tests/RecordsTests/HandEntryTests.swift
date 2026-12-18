import Foundation
import GRDB
import Platform
import Testing
@testable import Records

/// `HandEntry`, the one place hand-entry ranges are checked, and what an edit keeps (2.2, 3.2, 3.3,
/// 5.1, 5.2, 6.1, 6.2, 7.1–7.4, 8.1–8.4).
final class HandEntryTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "HandEntryTests-\(UUID())")
    private let storage: Storage
    private let log: EventLog
    private let now = Date(milliseconds: 1_765_000_000_000)

    init() throws {
        storage = try Storage(directory: directory, schema: [RecordsSchema.create])
        log = EventLog(storage: storage)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    @discardableResult
    private func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }

    private func read<T>(_ value: (Database) throws -> T) throws -> T {
        try storage.database.read(value)
    }

    // MARK: Ranges, at each boundary inside and outside

    struct IntakeCase: Sendable, CustomTestStringConvertible {
        let carbs: Int, protein: Int?, fat: Int?, alcohol: Double?
        let accepted: Bool
        var testDescription: String { "carbs \(carbs) protein \(String(describing: protein)) fat \(String(describing: fat)) alcohol \(String(describing: alcohol))" }
    }

    static let intakeCases: [IntakeCase] = [
        // Carbohydrate 1–999 g.
        IntakeCase(carbs: 0, protein: nil, fat: nil, alcohol: nil, accepted: false),
        IntakeCase(carbs: 1, protein: nil, fat: nil, alcohol: nil, accepted: true),
        IntakeCase(carbs: 999, protein: nil, fat: nil, alcohol: nil, accepted: true),
        IntakeCase(carbs: 1000, protein: nil, fat: nil, alcohol: nil, accepted: false),
        // From 0 g where alcohol is given.
        IntakeCase(carbs: -1, protein: nil, fat: nil, alcohol: 2.2, accepted: false),
        IntakeCase(carbs: 0, protein: nil, fat: nil, alcohol: 2.2, accepted: true),
        IntakeCase(carbs: 999, protein: nil, fat: nil, alcohol: 2.2, accepted: true),
        IntakeCase(carbs: 1000, protein: nil, fat: nil, alcohol: 2.2, accepted: false),
        // Protein and fat 0–999 g.
        IntakeCase(carbs: 30, protein: -1, fat: nil, alcohol: nil, accepted: false),
        IntakeCase(carbs: 30, protein: 0, fat: nil, alcohol: nil, accepted: true),
        IntakeCase(carbs: 30, protein: 999, fat: nil, alcohol: nil, accepted: true),
        IntakeCase(carbs: 30, protein: 1000, fat: nil, alcohol: nil, accepted: false),
        IntakeCase(carbs: 30, protein: nil, fat: -1, alcohol: nil, accepted: false),
        IntakeCase(carbs: 30, protein: nil, fat: 0, alcohol: nil, accepted: true),
        IntakeCase(carbs: 30, protein: nil, fat: 999, alcohol: nil, accepted: true),
        IntakeCase(carbs: 30, protein: nil, fat: 1000, alcohol: nil, accepted: false),
        // Alcohol 0.1–30.0 standard drinks, to one decimal place.
        IntakeCase(carbs: 30, protein: nil, fat: nil, alcohol: 0.0, accepted: false),
        IntakeCase(carbs: 30, protein: nil, fat: nil, alcohol: 0.1, accepted: true),
        IntakeCase(carbs: 30, protein: nil, fat: nil, alcohol: 30.0, accepted: true),
        IntakeCase(carbs: 30, protein: nil, fat: nil, alcohol: 30.1, accepted: false),
        IntakeCase(carbs: 30, protein: nil, fat: nil, alcohol: 2.25, accepted: false),
    ]

    @Test(arguments: intakeCases) func carbohydrateRanges(_ c: IntakeCase) {
        let draft = try? HandEntry.intake(carbs: c.carbs, protein: c.protein, fat: c.fat, alcohol: c.alcohol, mark: HandEntry.manual, time: now, now: now)
        #expect((draft != nil) == c.accepted)
    }

    @Test(arguments: [(0, false), (1, true), (60, true), (61, false)])
    func insulinUnits(units: Int, accepted: Bool) {
        for kind in ["bolus", "basal"] {
            let draft = try? HandEntry.insulin(units: units, kind: kind, product: "Fiasp", time: now, now: now)
            #expect((draft != nil) == accepted, "\(units) U \(kind)")
        }
    }

    @Test(arguments: [("bolus", true), ("basal", true), ("Bolus", false), ("mixed", false), ("", false)])
    func insulinKinds(kind: String, accepted: Bool) {
        #expect(((try? HandEntry.insulin(units: 5, kind: kind, product: nil, time: now, now: now)) != nil) == accepted)
    }

    @Test(arguments: [(0.9, false), (1.0, true), (30.0, true), (30.1, false), (6.25, false)])
    func glucoseValues(value: Double, accepted: Bool) {
        #expect(((try? HandEntry.glucose(value: value, time: now, now: now)) != nil) == accepted)
    }

    @Test(arguments: [(nil, true), (0, false), (1, true), (999, true), (1000, false)] as [(Int?, Bool)])
    func activityMinutes(minutes: Int?, accepted: Bool) {
        for kind in ActivityKind.allCases {
            let draft = try? HandEntry.activity(kind: kind, minutes: minutes, time: now, now: now)
            #expect((draft != nil) == accepted, "\(kind) \(String(describing: minutes))")
        }
    }

    @Test func aTimeOneMillisecondAfterThePresentMomentIsRefusedInEveryMode() {
        let later = now + 0.001
        let earlier = now - 86_400
        for (time, accepted) in [(later, false), (now, true), (earlier, true)] {
            let results: [Bool] = [
                (try? HandEntry.intake(carbs: 30, protein: nil, fat: nil, alcohol: nil, mark: HandEntry.manual, time: time, now: now)) != nil,
                (try? HandEntry.insulin(units: 5, kind: "bolus", product: nil, time: time, now: now)) != nil,
                (try? HandEntry.glucose(value: 6.2, time: time, now: now)) != nil,
                (try? HandEntry.activity(kind: .walk, minutes: nil, time: time, now: now)) != nil,
            ]
            #expect(results == Array(repeating: accepted, count: 4), "\(time)")
        }
        #expect(throws: EntryError.outOfRange) {
            try HandEntry.glucose(value: 6.2, time: later, now: self.now)
        }
    }

    @Test func theActivityKindsAreStoredAsTheirNames() {
        #expect(ActivityKind.allCases.map(\.rawValue) == ["swim", "water polo", "cycle", "run", "walk", "gym", "other"])
    }

    // MARK: What each mode writes

    @Test func anIntakeIsGramsWithItsMarkAndOnlyTheMacrosEntered() throws {
        let draft = try HandEntry.intake(carbs: 17, protein: nil, fat: 0, alcohol: 2.2, mark: HandEntry.quickAdd, time: now, now: now)
        #expect(draft.type == .intake && draft.value == 17 && draft.kind == nil && draft.mark == "quick add" && draft.time == now)
        #expect(draft.detail == ["fat_g": .number(0), "alcohol_std": .number(2.2)])
    }

    @Test func anEmptyMacroAndATypedZeroAreStoredDifferently() throws {
        let empty = try HandEntry.intake(carbs: 30, protein: nil, fat: nil, alcohol: nil, mark: HandEntry.manual, time: now, now: now)
        let zero = try HandEntry.intake(carbs: 30, protein: 0, fat: 0, alcohol: nil, mark: HandEntry.manual, time: now, now: now)
        try write { db in
            try log.insert(empty, in: db)
            try log.insert(zero, in: db)
        }
        let stored = try read { try String?.fetchAll($0, sql: "SELECT detail FROM event ORDER BY seq") }
        #expect(stored == [nil, #"{"fat_g":0,"protein_g":0}"#])
    }

    @Test func anInsulinDoseHoldsItsUnitsKindAndProduct() throws {
        let draft = try HandEntry.insulin(units: 12, kind: "bolus", product: "Fiasp", time: now, now: now)
        #expect(draft.type == .insulin && draft.value == 12 && draft.kind == "bolus" && draft.mark == "manual")
        #expect(draft.detail == ["product": .string("Fiasp")])
        #expect(try HandEntry.insulin(units: 12, kind: "basal", product: nil, time: now, now: now).detail.isEmpty)
    }

    @Test func glucoseGivesAManualBglReading() throws {
        let draft = try HandEntry.glucose(value: 6.2, time: now, now: now)
        #expect(draft.kind == "bgl" && draft.mark == "manual" && draft.value == 6.2 && draft.time == now)
    }

    @Test func anActivityIsItsKindAndOptionalMinutesEndingAtItsTime() throws {
        let timed = try HandEntry.activity(kind: .waterPolo, minutes: 45, time: now, now: now)
        #expect(timed.type == .activity && timed.kind == "water polo" && timed.value == 45 && timed.mark == "manual")
        #expect(timed.time == now && timed.detail.isEmpty)
        let untimed = try HandEntry.activity(kind: .walk, minutes: nil, time: now, now: now)
        #expect(untimed.value == nil)
    }

    // MARK: Editing (8.1–8.4)

    private func event(_ type: EventType, mark: String?) -> Event {
        Event(seq: 1, id: UUID(), type: type, time: now, zone: "UTC", zoneOffset: 0, value: 1, kind: nil, mark: mark, detail: [:])
    }

    private func reading(_ kind: String, mark: String) -> Reading {
        Reading(seq: 1, time: now, value: 6, kind: kind, mark: mark, zone: "UTC", zoneOffset: 0)
    }

    @Test func whichRecordsAreEditable() {
        #expect(event(.intake, mark: "manual").isEditable)
        #expect(event(.intake, mark: "quick add").isEditable)
        #expect(event(.insulin, mark: "manual").isEditable)
        #expect(event(.insulin, mark: "scheduled").isEditable)
        #expect(event(.activity, mark: "manual").isEditable)
        #expect(!event(.activity, mark: "health").isEditable)
        #expect(!event(.activity, mark: nil).isEditable)
        #expect(!event(.meal, mark: nil).isEditable)
        #expect(!event(.meal, mark: "manual").isEditable)
        #expect(!event(EventType(rawValue: "sleep"), mark: "manual").isEditable)
        #expect(reading("bgl", mark: "manual").isEditable)
        #expect(!reading("bgl", mark: "contour").isEditable)
        #expect(!reading("cgm", mark: "libre").isEditable)
    }

    /// Inserts `draft`, applies `edit` with the stored time or `newTime`, updates, and reads it back.
    private func roundTrip(_ draft: EventDraft, edit: EventDraft, newTime: Date? = nil) throws -> (before: Event, after: Event) {
        var draft = draft
        draft.id = UUID()
        let before = try write { try log.insert(draft, in: $0) }
        var edit = edit
        edit.time = newTime ?? before.time
        try write { try log.update(HandEntry.edit(before, to: edit), in: $0) }
        let after = try #require(try read { try log.event(before.id, in: $0) })
        return (before, after)
    }

    @Test func eachEditableEventTypeKeepsItsIdentityMarkAndTime() throws {
        let edits: [(EventDraft, EventDraft)] = [
            (
                try HandEntry.intake(carbs: 30, protein: 5, fat: nil, alcohol: nil, mark: HandEntry.quickAdd, time: now - 600, now: now),
                try HandEntry.intake(carbs: 45, protein: nil, fat: 3, alcohol: 1.5, mark: HandEntry.manual, time: now, now: now)
            ),
            (
                try HandEntry.insulin(units: 4, kind: "bolus", product: "Fiasp", time: now - 600, now: now),
                try HandEntry.insulin(units: 6, kind: "bolus", product: "Fiasp", time: now, now: now)
            ),
            (
                try HandEntry.activity(kind: .run, minutes: 30, time: now - 600, now: now),
                try HandEntry.activity(kind: .swim, minutes: nil, time: now, now: now)
            ),
        ]
        for (draft, edit) in edits {
            let (before, after) = try roundTrip(draft, edit: edit)
            #expect(after.id == before.id && after.seq == before.seq && after.type == before.type, "\(draft.type)")
            #expect(after.mark == before.mark && after.time == before.time, "\(draft.type)")
            #expect(after.value == edit.value && after.kind == edit.kind, "\(draft.type)")
        }
        let intake = try #require(try read { try log.latest(in: .intake, before: now + 1, in: $0) })
        #expect(intake.mark == "quick add")
        #expect(intake.detail == ["fat_g": .number(3), "alcohol_std": .number(1.5)])
    }

    @Test func aTimeTheUserSetsIsSaved() throws {
        let draft = try HandEntry.activity(kind: .walk, minutes: 20, time: now - 600, now: now)
        let (_, after) = try roundTrip(draft, edit: draft, newTime: now - 7200)
        #expect(after.time == now - 7200)
    }

    @Test func aGlucoseEditKeepsTheReadingsIdentityAndMark() throws {
        let stored = try #require(try write { try log.insert([try HandEntry.glucose(value: 6.2, time: now - 600, now: now)], in: $0) }.first)
        var edit = try HandEntry.glucose(value: 12.1, time: now, now: now)
        edit.time = stored.time
        try write { try log.update(HandEntry.edit(stored, to: edit), in: $0) }

        let after = try #require(try read { try log.latestReading(kind: "bgl", before: now + 1, in: $0) })
        #expect(after.seq == stored.seq && after.mark == "manual" && after.kind == "bgl")
        #expect(after.value == 12.1 && after.time == stored.time)

        edit.time = now - 60
        try write { try log.update(HandEntry.edit(after, to: edit), in: $0) }
        #expect(try read { try log.latestReading(kind: "bgl", before: now + 1, in: $0) }?.time == now - 60)
    }

    @Test func anInsulinEditChangesTheProductOnlyWhenTheKindChanges() throws {
        let draft = try HandEntry.insulin(units: 4, kind: "bolus", product: "Fiasp", time: now - 600, now: now)
        // The form passes the product set for the kind; the stored one stays while the kind does.
        let sameKind = try HandEntry.insulin(units: 5, kind: "bolus", product: "NovoRapid", time: now, now: now)
        let (_, kept) = try roundTrip(draft, edit: sameKind)
        #expect(kept.detail["product"] == .string("Fiasp") && kept.value == 5)

        let otherKind = try HandEntry.insulin(units: 5, kind: "basal", product: "Lantus", time: now, now: now)
        let (_, changed) = try roundTrip(draft, edit: otherKind)
        #expect(changed.detail["product"] == .string("Lantus") && changed.kind == "basal")
    }

    @Test func anEditKeepsDetailKeysAnotherModuleWrote() throws {
        var draft = try HandEntry.insulin(units: 4, kind: "bolus", product: "Fiasp", time: now - 600, now: now)
        draft.detail["calculation"] = .string("snapshot")
        let edit = try HandEntry.insulin(units: 6, kind: "bolus", product: nil, time: now, now: now)
        let (_, after) = try roundTrip(draft, edit: edit)
        #expect(after.detail == ["product": .string("Fiasp"), "calculation": .string("snapshot")])
    }

    // MARK: The last manual activity's kind (7.2)

    @Test func theLastManualActivityKindIsTheNewestByTimeAndWalkWithNone() throws {
        #expect(try read { try log.lastManualActivityKind(in: $0) } == .walk)

        try write { db in
            // Inserted newest first, so time and not seq decides.
            try log.insert(try HandEntry.activity(kind: .swim, minutes: nil, time: now - 60, now: now), in: db)
            try log.insert(try HandEntry.activity(kind: .run, minutes: 30, time: now - 3600, now: now), in: db)
            try log.insert(EventDraft(type: .activity, time: now, kind: "gym", mark: "health"), in: db)
        }
        #expect(try read { try log.lastManualActivityKind(in: $0) } == .swim)
    }
}
