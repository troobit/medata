import Dosing
import FoodLookup
import Foundation
import MedataKit
import Platform
import Records
import Training
import Voice

/// What voice has of its own over the app's data.
struct VoiceParts {
    let settings: VoiceSettings.Store
    let journal: VoiceJournal
    let resolver: VoiceResolver
}

/// A record voice stored or removed.
nonisolated struct Recorded: Equatable, Sendable {
    let ref: RecordRef
    /// What Siri says of it: `4 units bolus, 14:05` (voice 1.3).
    let line: String
    /// Whether a dose was the scheduled one, where that has to be asked (dosing 11.10).
    let question: ScheduleQuestion?
}

/// How a request came, and the values or text it came with.
nonisolated struct Heard: Equatable, Sendable {
    var route: SpokenRequestRecord.Route
    /// Siri's values, or the dictated words under `text`.
    var received: [String: Detail.Value]
}

extension Heard {
    /// The whole sentence, also where the record is one of several.
    nonisolated init(_ item: SpokenEntryModel.Item) {
        self.init(route: .dictation, received: ["text": .string(item.sentence)])
    }
}

enum VoiceError: Error {
    /// The phone has not been unlocked since it restarted, so the database cannot be opened.
    case noData
}

enum QuickAddError: Error {
    /// The record has no name and none was given, or the one given is no preset's: it is asked for.
    case needsName
    /// Nothing is stored that can be a quick add.
    case noRecord
}

/// What Siri's tools work through. It holds no rule of its own: a record is written by what the entry
/// sheet writes through, and removed by what Records deletes through. Made once, in `MedataApp.init`.
final class VoiceServices {
    /// What it works over, once the database is open.
    struct Parts {
        let entry: EntryServices
        let deletion: RecordDeletion
        let voice: VoiceParts
        /// What developer mode keeps of the requests (7.2).
        let requests: SpokenRequestStore
    }

    private let open: () -> Parts?
    private let log: Log

    /// `open` is called for each request, as a tool can run in a launch whose first try to open the database failed.
    init(log: Log = Log(category: "voice"), open: @escaping () -> Parts?) {
        self.log = log
        self.open = open
    }

    convenience init(access: DataAccess) {
        self.init { access.open().map { Parts(entry: $0.entry, deletion: $0.deletion, voice: $0.voice, requests: $0.training.spoken) } }
    }

    /// Throws where the database cannot be opened.
    func resolver() throws -> VoiceResolver {
        try parts().voice.resolver
    }

    // MARK: Writing

    /// Stores the record and gives its line. A throw is a record not stored: nothing after the write
    /// can fail, so a stored dose is never said not to be (1.3).
    func record(_ understood: Understood, heard: Heard) async throws -> Recorded {
        let request = LogField.named("request", .code(understood.request))
        log.info("voice.request", request, .named("route", .code(heard.route.rawValue)))
        do {
            let parts = try parts()
            var kept = SpokenRequestRecord(understood, heard, at: parts.entry.now())
            defer { parts.requests.keep(kept) }
            let (record, recorded) = try await write(understood, through: parts.entry)
            (kept.outcome, kept.record, kept.line, kept.recorded) = (.recorded, recorded.ref, recorded.line, record.stored)
            parts.voice.journal.add(recorded.ref)
            log.info("voice.recorded", request)
            return recorded
        } catch {
            log.error("voice.failed", request)
            throw error
        }
    }

    private func write(_ understood: Understood, through entry: EntryServices) async throws -> (Record, Recorded) {
        let now = entry.now()
        if case .dose(let units, let kind, let time) = understood {
            let (event, outcome) = try await InsulinDoseSaver(schedules: entry.schedules)
                .write(NewInsulinDose(units: units, kind: kind, time: time ?? now), opening: nil, adjust: nil)
            let question: ScheduleQuestion? = if case .ask(let question) = outcome { question } else { nil }
            return (.event(event), Recorded(ref: .event(event.id), line: EventText.spoken(event), question: question))
        }
        let draft: EntryDraft = switch try understood.draft(product: entry.product, now: now) {
        case .event(let draft): .event(draft)
        case .reading(let draft): .reading(draft)
        }
        let record = try await entry.write(draft, replacing: nil)
        return (record, Recorded(ref: record.ref, line: line(record, of: understood), question: nil))
    }

    /// The stored record in words. A food's and a quick add's line leave out the time, which is
    /// added where it was said (Q35).
    private func line(_ record: Record, of understood: Understood) -> String {
        guard case .event(let event) = record, case .intake(let intake) = understood, intake.spoken != nil else { return record.spoken }
        let line = intake.match.map { MealText.spoken($0, carbohydrate: Int(event.value ?? 0)) } ?? record.spoken
        return intake.time == nil ? line : "\(line), \(EventText.time(event.time))"
    }

    /// Notes a request the user left at a question; nothing is recorded (7.2).
    func abandoned(_ request: SpokenRequest, heard: Heard, at missing: Missing?) {
        log.info("voice.request", .named("request", .code(request.name)), .named("route", .code(heard.route.rawValue)))
        guard let parts = open() else { return }
        parts.requests.keep(SpokenRequestRecord(
            at: parts.entry.now(), route: heard.route, request: request.name, received: heard.received, missing: missing?.name, outcome: .abandoned
        ))
    }

    /// `Yes` to the question a recorded dose left (dosing 11.10).
    func confirm(_ question: ScheduleQuestion) {
        open()?.entry.confirm(question)
    }

    // MARK: Dictated on the entry sheet

    /// Notes a record the entry sheet stored from a dictated sentence: for undo, and in developer mode
    /// with the food matched and what was stored (6.2, 7.2).
    func saved(_ record: Record, from item: SpokenEntryModel.Item) {
        guard let request = item.request, let parts = open() else { return }
        var kept = SpokenRequestRecord(
            at: parts.entry.now(), route: .dictation, request: request.name, received: Heard(item).received, outcome: .recorded
        )
        if case .complete(let understood) = item.resolution { kept.matched = .init(understood) }
        (kept.record, kept.recorded) = (record.ref, record.stored)
        parts.requests.keep(kept)
        parts.voice.journal.add(record.ref)
        log.info("voice.recorded", .named("request", .code(request.name)))
    }

    /// Notes a dictated record the user left unsaved (7.2).
    func left(_ item: SpokenEntryModel.Item) {
        guard let request = item.request else { return }
        let missing: Missing? = if case .needs(let missing) = item.resolution { missing } else { nil }
        abandoned(request, heard: Heard(item), at: missing)
    }

    // MARK: Undoing

    /// Removes the newest record voice wrote that is still stored; nil where there is none (5.2).
    func undoLast() async throws -> Recorded? {
        for ref in try parts().voice.journal.newestFirst() {
            if let removed = try await undo(ref) { return removed }
        }
        return nil
    }

    /// Removes the record as a swipe in Records does, and gives its line. Nil where it was already gone.
    func undo(_ ref: RecordRef) async throws -> Recorded? {
        let parts = try parts()
        let record = try await parts.entry.record(ref)
        let removed = if let record { try await remove(record, through: parts) } else { false }
        parts.voice.journal.remove(ref)
        guard let record, removed else { return nil }
        log.info("voice.undone")
        return Recorded(ref: ref, line: record.spoken, question: nil)
    }

    private func remove(_ record: Record, through parts: Parts) async throws -> Bool {
        let kept = parts.requests.markUndone(record.ref)
        do {
            return try await parts.deletion.delete(record.scope) > 0
        } catch {
            kept.map(parts.requests.putBack)
            throw error
        }
    }

    // MARK: The card

    /// What the card shows of the record as it is stored now. Nil once it is removed.
    func card(_ ref: RecordRef?) async throws -> RecordCard.Content? {
        let entry = try parts().entry
        guard let ref, let record = try await entry.record(ref) else { return nil }
        switch record {
        case .event(let event):
            // A quick add's line names it.
            let name = event.mark == HandEntry.quickAdd ? nil : event.food
            let quickAdd = Preset(event)
            let isSaved = quickAdd.map { entry.presets.all().contains(like: $0) } ?? false
            return RecordCard.Content(record: ref, symbol: RecordSymbol(event), name: name, line: record.spoken, offersQuickAdd: quickAdd != nil && !isSaved)
        case .reading(let reading):
            return RecordCard.Content(record: ref, symbol: RecordSymbol(readingKind: reading.kind), name: nil, line: record.spoken, offersQuickAdd: false)
        }
    }

    // MARK: Quick adds

    /// Saves a meal or an intake as a quick add, under `name` or the record's own (9.1, 9.2). `ref` nil is
    /// the meal or intake with the latest time, however it was recorded.
    func saveQuickAdd(from ref: RecordRef?, name: String?) async throws -> Preset {
        let entry = try parts().entry
        guard let event = try await entry.food(ref), var quickAdd = Preset(event) else { throw QuickAddError.noRecord }
        if let name { quickAdd.name = name }
        guard let valid = try? Presets.validated(quickAdd) else { throw QuickAddError.needsName }
        try entry.presets.save(valid)
        return valid
    }

    private func parts() throws -> Parts {
        guard let parts = open() else { throw VoiceError.noData }
        return parts
    }
}

extension [Preset] {
    /// Whether one has the same name and figures.
    fileprivate func contains(like preset: Preset) -> Bool {
        contains { Preset(id: preset.id, name: $0.name, carbs: $0.carbs, protein: $0.protein, fat: $0.fat, alcohol: $0.alcohol) == preset }
    }
}

extension EntryServices {
    /// The stored record; nil where it is no longer there. A reading of a glucose source is none of
    /// voice's: a new database numbers its readings from 1 again, and the journal outlives the old one.
    func record(_ ref: RecordRef) async throws -> Record? {
        let log = log
        return try await database.read { db in
            switch ref {
            case .event(let id): try log.event(id, in: db).map(Record.event)
            case .reading(let seq): try log.reading(seq, in: db).flatMap { $0.isEditable ? .reading($0) : nil }
            }
        }
    }
}

extension EntryServices {
    /// The stored event `ref` names, or for nil the meal or intake with the latest time.
    fileprivate func food(_ ref: RecordRef?) async throws -> Event? {
        let log = log
        return try await database.read { db in
            switch ref {
            case .event(let id): try log.event(id, in: db)
            case .reading: nil
            case nil:
                try [RecordStream.meal, .intake].compactMap { try log.latest(in: $0, before: .distantFuture, in: db) }
                    .max { ($0.time, $0.seq) < ($1.time, $1.seq) }
            }
        }
    }
}

extension Record {
    nonisolated var ref: RecordRef {
        switch self {
        case .event(let event): .event(event.id)
        case .reading(let reading): .reading(reading.seq)
        }
    }

    /// The one row, for a deletion.
    fileprivate nonisolated var scope: DeletionScope {
        switch self {
        case .event(let event): .rows(events: [event.seq], readings: [])
        case .reading(let reading): .rows(events: [], readings: [reading.seq])
        }
    }

    /// What a kept request says the record held.
    fileprivate nonisolated var stored: SpokenRequestRecord.Stored {
        switch self {
        case .event(let event): .init(value: event.value, kind: event.kind, time: event.time)
        case .reading(let reading): .init(value: reading.value, kind: reading.kind, time: reading.time)
        }
    }

    fileprivate nonisolated var spoken: String {
        switch self {
        case .event(let event): EventText.spoken(event)
        case .reading(let reading): EventText.spoken(reading)
        }
    }
}

extension SpokenRequestRecord {
    /// A request about to be written: `failed`, until its record is stored.
    fileprivate nonisolated init(_ understood: Understood, _ heard: Heard, at time: Date) {
        self.init(at: time, route: heard.route, request: understood.request, received: heard.received, outcome: .failed)
        matched = Matched(understood)
    }
}

extension SpokenRequestRecord.Matched {
    /// The food a source gave, or the quick add; nil where nothing was looked up.
    fileprivate nonisolated init?(_ understood: Understood) {
        guard case .intake(let intake) = understood else { return nil }
        if let match = intake.match {
            self.init(
                food: match.food, source: match.source.name, sourceKind: match.source.kind.rawValue, grams: match.amount?.grams,
                isStated: match.amount?.isStated ?? false
            )
        } else if intake.mark == HandEntry.quickAdd, let name = intake.name {
            self.init(food: name, source: "Quick add", sourceKind: FoodSource.Kind.quickAdd.rawValue, grams: nil, isStated: false)
        } else {
            return nil
        }
    }
}
