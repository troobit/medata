import Foundation
import Testing
@testable import Records

/// Which records can be edited and what an edit changes (records 7.2, 8.1–8.4).
struct EditingTests {
    private let records: RecordsDatabase
    private var log: EventLog { records.log }
    private let now = base + 3600

    init() throws {
        records = try RecordsDatabase()
    }

    // MARK: isEditable (8.1)

    @Test(arguments: [nil, "manual", "quick add", "scheduled"])
    func everyIntakeAndInsulinDoseIsEditable(mark: String?) throws {
        #expect(try records.insert(draft(.intake, value: 30, mark: mark)).isEditable)
        #expect(try records.insert(draft(.insulin, value: 4, kind: "bolus", mark: mark)).isEditable)
    }

    @Test func anActivityIsEditableOnlyWhenMarkedManual() throws {
        #expect(try records.insert(draft(.activity, kind: "walk", mark: "manual")).isEditable)
        #expect(try !records.insert(draft(.activity, kind: "walk", mark: "watch")).isEditable)
        #expect(try !records.insert(draft(.activity, kind: "walk")).isEditable)
    }

    @Test(arguments: [nil, "manual"])
    func aMealOrAnUnknownTypeIsNotEditable(mark: String?) throws {
        #expect(try !records.insert(draft(.meal, value: 47, mark: mark)).isEditable)
        #expect(try !records.insert(draft(EventType(rawValue: "ketone"), value: 0.4, mark: mark)).isEditable)
    }

    @Test func aReadingIsEditableOnlyWhenMarkedManual() throws {
        let written = try records.insert([
            reading("bgl", mark: "manual"), reading("bgl", mark: "meter"), reading("cgm", mark: "sensor"),
        ])
        #expect(written.map(\.isEditable) == [true, false, false])
    }

    // MARK: Round trips (8.2, 8.3)

    @Test(arguments: ["manual", "quick add"])
    func anEditedIntakeKeepsItsIdentityMarkAndTime(mark: String) throws {
        let stored = try records.insert(
            try HandEntry.intake(carbs: 30, protein: 5, alcohol: 1.5, mark: mark, time: ms(57), now: now)
        )
        // The form builds its draft as a new entry would; the mark it names is not the stored one.
        let edited = HandEntry.edit(stored, to: try HandEntry.intake(carbs: 45, fat: 0, time: stored.time, now: now))
        try records.write { try log.update(edited, in: $0) }

        let read = try #require(try records.read { try log.event(stored.id, in: $0) })
        #expect(read == edited)
        #expect(read.seq == stored.seq)
        #expect(read.id == stored.id)
        #expect(read.mark == mark)
        #expect(read.time == ms(57))
        #expect(read.value == 45)
        #expect(read.detail == ["fat_g": .number(0)])
    }

    @Test func anEditedInsulinDoseKeepsItsIdentityMarkAndTime() throws {
        let stored = try records.insert(
            try HandEntry.insulin(units: 12, kind: .bolus, product: "NovoRapid", time: ms(57), now: now)
        )
        let edited = HandEntry.edit(
            stored, to: try HandEntry.insulin(units: 10, kind: .bolus, product: "NovoRapid", time: stored.time, now: now)
        )
        try records.write { try log.update(edited, in: $0) }

        let read = try #require(try records.read { try log.event(stored.id, in: $0) })
        #expect(read.id == stored.id)
        #expect(read.mark == "manual")
        #expect(read.time == ms(57))
        #expect(read.value == 10)
        #expect(read.kind == "bolus")
    }

    @Test func anEditedActivityKeepsItsIdentityMarkAndTime() throws {
        let stored = try records.insert(try HandEntry.activity(kind: .walk, minutes: 45, time: ms(57), now: now))
        let edited = HandEntry.edit(stored, to: try HandEntry.activity(kind: .swim, minutes: nil, time: stored.time, now: now))
        try records.write { try log.update(edited, in: $0) }

        let read = try #require(try records.read { try log.event(stored.id, in: $0) })
        #expect(read.id == stored.id)
        #expect(read.mark == "manual")
        #expect(read.time == ms(57))
        #expect(read.value == nil)
        #expect(read.kind == "swim")
    }

    @Test func anEditedReadingKeepsItsIdentityMarkAndTime() throws {
        let stored = try #require(try records.insert([try HandEntry.glucose(value: 6.2, time: ms(57), now: now)]).first)
        let edited = HandEntry.edit(stored, to: try HandEntry.glucose(value: 12.1, time: stored.time, now: now))
        try records.write { try log.update(edited, in: $0) }

        let read = try records.read { try log.readings(kind: "bgl", from: base, to: now, in: $0) }
        #expect(read == [edited])
        #expect(read.first?.seq == stored.seq)
        #expect(read.first?.mark == "manual")
        #expect(read.first?.time == ms(57))
        #expect(read.first?.value == 12.1)
    }

    @Test func anEditThatSetsTheTimeMovesTheRecord() throws {
        let event = try records.insert(try HandEntry.intake(carbs: 30, time: base + 600, now: now))
        let editedEvent = HandEntry.edit(event, to: try HandEntry.intake(carbs: 30, time: base + 60, now: now))
        let reading = try #require(try records.insert([try HandEntry.glucose(value: 6.2, time: base + 600, now: now)]).first)
        let editedReading = HandEntry.edit(reading, to: try HandEntry.glucose(value: 6.2, time: base + 120, now: now))
        try records.write { db in
            try log.update(editedEvent, in: db)
            try log.update(editedReading, in: db)
        }

        #expect(try records.read { try log.event(event.id, in: $0) }?.time == base + 60)
        #expect(try records.read { try log.latestReading(kind: "bgl", before: now, in: $0) }?.time == base + 120)
    }

    /// Another module's keys on the same event are not the entry sheet's to change (dosing 9.5).
    @Test func anEditKeepsDetailKeysItDoesNotOwn() throws {
        var draft = try HandEntry.insulin(units: 12, kind: .bolus, product: "NovoRapid", time: base, now: now)
        draft.detail["calculation"] = .object(["carbs": .number(62)])
        let stored = try records.insert(draft)

        let edited = HandEntry.edit(
            stored, to: try HandEntry.insulin(units: 10, kind: .basal, product: "Tresiba", time: base, now: now)
        )
        #expect(edited.detail == ["product": .string("Tresiba"), "calculation": .object(["carbs": .number(62)])])
    }

    // MARK: Product (8.4)

    @Test func anInsulinEditKeepsTheProductWhileTheKindIsTheSame() throws {
        let stored = try records.insert(
            try HandEntry.insulin(units: 12, kind: .bolus, product: "NovoRapid", time: base, now: now)
        )
        // The settings name another bolus product by the time of the edit.
        let edited = HandEntry.edit(
            stored, to: try HandEntry.insulin(units: 10, kind: .bolus, product: "Fiasp", time: base, now: now)
        )
        #expect(edited.product == "NovoRapid")

        let unnamed = HandEntry.edit(
            stored, to: try HandEntry.insulin(units: 10, kind: .bolus, product: nil, time: base, now: now)
        )
        #expect(unnamed.product == "NovoRapid")
    }

    @Test func anInsulinEditTakesTheNewKindsProductWhenTheKindChanges() throws {
        let stored = try records.insert(
            try HandEntry.insulin(units: 12, kind: .bolus, product: "NovoRapid", time: base, now: now)
        )
        let edited = HandEntry.edit(
            stored, to: try HandEntry.insulin(units: 12, kind: .basal, product: "Tresiba", time: base, now: now)
        )
        #expect(edited.kind == "basal")
        #expect(edited.product == "Tresiba")

        // No product is set for the new kind: the other kind's name does not stay on the dose.
        let unnamed = HandEntry.edit(
            stored, to: try HandEntry.insulin(units: 12, kind: .basal, product: nil, time: base, now: now)
        )
        #expect(unnamed.product == nil)
    }

    // MARK: The last activity kind (7.2)

    @Test func theLastManualActivityKindIsWalkWhenThereIsNone() throws {
        try records.insert(draft(.activity, kind: "swim", mark: "watch"))
        try records.insert(draft(.intake, value: 30, kind: "gym", mark: "manual"))
        #expect(try records.read { try log.lastManualActivityKind(in: $0) } == .walk)
    }

    @Test func theLastManualActivityKindIsThatOfTheNewestTimeNotTheLastWritten() throws {
        try records.insert(try HandEntry.activity(kind: .swim, minutes: nil, time: base + 600, now: now))
        try records.insert(try HandEntry.activity(kind: .gym, minutes: 30, time: base + 60, now: now))
        try records.insert(draft(.activity, at: base + 900, kind: "run", mark: "watch"))
        #expect(try records.read { try log.lastManualActivityKind(in: $0) } == .swim)

        try records.insert(try HandEntry.activity(kind: .waterPolo, minutes: nil, time: base + 601, now: now))
        #expect(try records.read { try log.lastManualActivityKind(in: $0) } == .waterPolo)
    }
}
