import Dosing
import FoodLookup
import Foundation
import MedataKit
import Navigation
import Platform
import Records
import Training
import Voice

/// What voice holds over the app's data: the switch, the list of what it wrote last, and the resolver over
/// the app's presets and lookup.
struct VoiceData {
    let settings: VoiceSettings.Store
    let journal: VoiceJournal
    let resolver: VoiceResolver
}

/// A record voice wrote or removed, and what is said of it.
nonisolated struct Recorded: Equatable, Sendable {
    let ref: RecordRef
    /// `4 units bolus, 14:05`, read from the stored record.
    let line: String
    /// Whether the dose is a scheduled one taken early, to be asked (dosing 11.10).
    let question: ScheduleQuestion?
}

/// How a request reached Medata, and what arrived.
nonisolated struct Heard: Equatable, Sendable {
    /// `siri` or `dictation`, as a kept request stores it. A shortcut's run arrives as Siri's does.
    typealias Route = SpokenRequestRecord.Route

    var route: Route
    /// The values as they arrived, or the dictated text under `text`.
    var received: [String: Detail.Value]
}

nonisolated enum VoiceFailure: Error {
    /// The database cannot be opened, as before the first unlock after a restart.
    case noData
    /// A dose was saved and is not among the stored events.
    case notStored
}

nonisolated enum QuickAddError: Error {
    /// The record has no name and none was given.
    case needsName
    /// No meal or intake is stored, or the record named is not one.
    case noRecord
}

/// What the tools work through (voice design, Writing through Siri). It holds no rule of its own: a record is
/// made by `Understood.draft`, written by the entry sheet's writers and removed by `RecordDeletion`.
@Observable final class VoiceServices {
    /// What the app's data gives voice once the database is open.
    struct Source {
        var entry: EntryServices
        var deletion: RecordDeletion
        var voice: VoiceData
        /// What developer mode keeps of each request.
        var kept: SpokenRequestStore
    }

    @ObservationIgnored private let router: AppRouter
    @ObservationIgnored private let prefill: EntryPrefill
    @ObservationIgnored private let open: () -> Source?
    @ObservationIgnored private let log = Log(category: "voice")

    /// `open` gives the data, opening the database where it is not open yet; nil where it cannot be.
    init(router: AppRouter, prefill: EntryPrefill, open: @escaping () -> Source?) {
        self.router = router
        self.prefill = prefill
        self.open = open
    }

    /// The resolver over the app's lookup and presets. Throws where the database cannot be opened.
    func resolver() throws -> VoiceResolver {
        try source().voice.resolver
    }

    /// Writes the record, notes it, and reads its line back. A throw has written nothing. Either way the
    /// request is kept while developer mode is on.
    func record(_ understood: Understood, heard: Heard) async throws -> Recorded {
        log.info("voice.request", .code(understood.request), .named("route", .code(heard.route.rawValue)))
        do {
            let source = try source()
            var kept = SpokenRequestRecord(
                at: source.entry.now(), route: heard.route, request: understood.request, received: heard.received,
                matched: understood.matched, outcome: .failed
            )
            defer { source.kept.keep(kept) }
            let (record, question) = try await write(understood, through: source.entry)
            source.voice.journal.add(record.ref)
            let line = Self.line(of: record, said: understood)
            (kept.recorded, kept.line, kept.record, kept.outcome) = (record.stored, line, record.ref, .recorded)
            log.info("voice.recorded", .code(understood.request))
            return Recorded(ref: record.ref, line: line, question: question)
        } catch {
            let error = error as NSError
            log.error("voice.failed", .code("\(error.domain).\(error.code)"))
            throw error
        }
    }

    /// Notes a record the entry sheet saved from dictation, as `record` notes one it wrote: it joins the list
    /// undo works back through, and its request is kept while developer mode is on.
    func noted(_ record: Record, heard: Heard) {
        guard let source = open() else { return }
        log.info("voice.request", .code(record.request), .named("route", .code(heard.route.rawValue)))
        source.voice.journal.add(record.ref)
        source.kept.keep(SpokenRequestRecord(
            at: source.entry.now(), route: heard.route, request: record.request, received: heard.received, recorded: record.stored,
            line: Self.line(of: record, said: nil), record: record.ref, outcome: .recorded
        ))
        log.info("voice.recorded", .code(record.request))
    }

    /// Removes the newest record voice wrote that is still stored. Nil where there is none.
    func undoLast() async throws -> Recorded? {
        for ref in try source().voice.journal.newestFirst() {
            if let undone = try await undo(ref) { return undone }
        }
        return nil
    }

    /// Removes the record as a swipe in Records does, and returns its line as it was. Nil where it is not stored.
    func undo(_ ref: RecordRef) async throws -> Recorded? {
        let source = try source()
        guard let stored = try await source.entry.stored(ref) else {
            source.voice.journal.remove(ref)
            return nil
        }
        // Marked before the deletion, whose clean-up would otherwise take the request with the record (Q45).
        let kept = source.kept.markUndone(ref)
        do {
            switch stored {
            case .event(let event): try await source.deletion.delete(.rows(events: [event.seq], readings: []))
            case .reading(let reading): try await source.deletion.delete(.rows(events: [], readings: [reading.seq]))
            }
        } catch {
            source.kept.putBack(kept)
            throw error
        }
        source.voice.journal.remove(ref)
        self.log.info("voice.undone")
        return Recorded(ref: ref, line: Self.line(of: stored, said: nil), question: nil)
    }

    /// The stored record a reference names, for its card. Nil where it is no longer stored.
    func stored(_ ref: RecordRef) async throws -> Record? {
        try await source().entry.stored(ref)
    }

    /// Hands the record to the Records page, which opens its editor on it (5.1).
    func adjust(_ ref: RecordRef) {
        prefill.openEditor(of: ref, through: router)
    }

    /// Saves a quick add from a stored meal or intake, under the name given or else the record's own, and
    /// returns it as stored. `ref` nil is the stored meal or intake with the latest time. A throw has saved
    /// nothing: `QuickAddError`, or `EntryError.outOfRange` for a name or figures a preset may not have.
    func saveQuickAdd(from ref: RecordRef?, name: String?) async throws -> Preset {
        let source = try source()
        let log = source.entry.log
        let event: Event? = try await source.entry.database.read { db in
            switch ref {
            case .event(let id): try log.event(id, in: db)
            case .reading: nil
            case nil: try [RecordStream.meal, .intake].compactMap { try log.latest(in: $0, before: .distantFuture, in: db) }
                .max { $0.time < $1.time }
            }
        }
        guard let event, event.type == .meal || event.type == .intake else { throw QuickAddError.noRecord }
        guard let name = name ?? QuickAddName.name(of: event) else { throw QuickAddError.needsName }
        let preset = try QuickAddName.preset(from: event, name: name)
        try source.entry.presets.save(preset)
        return preset
    }

    /// `Yes` to the question a dose left, as the app's own alert answers it (dosing 11.10).
    func confirm(_ question: ScheduleQuestion) {
        open()?.entry.confirm(question)
    }

    /// Keeps a request the user left at a question, with the value that was asked for. Nothing was recorded.
    func abandoned(_ request: SpokenRequest, heard: Heard, at missing: Missing?) {
        guard let source = open() else { return }
        source.kept.keep(SpokenRequestRecord(
            at: source.entry.now(), route: heard.route, request: request.name, received: heard.received, missing: missing?.value,
            outcome: .abandoned
        ))
    }

    // MARK: Private

    private func source() throws -> Source {
        guard let source = open() else { throw VoiceFailure.noData }
        return source
    }

    /// A dose goes to the saver the insulin form uses, with no calculation; anything else to the forms' write.
    private func write(_ understood: Understood, through entry: EntryServices) async throws -> (Record, ScheduleQuestion?) {
        switch (understood, try understood.draft(product: entry.product, now: entry.now())) {
        case (.dose(let units, let kind, _), .event(let draft)):
            let dose = NewInsulinDose(units: units, kind: kind, time: draft.time)
            let outcome = try await InsulinDoseSaver(schedules: entry.schedules).save(dose, opening: nil, adjust: nil)
            guard let stored = try await entry.stored(dose) else { throw VoiceFailure.notStored }
            if case .ask(let question) = outcome { return (.event(stored), question) }
            return (.event(stored), nil)
        case (_, .event(let draft)):
            return (try await entry.write(.event(draft), replacing: nil), nil)
        case (_, .reading(let draft)):
            return (try await entry.write(.reading(draft), replacing: nil), nil)
        }
    }

    /// The line of a stored record. A food just looked up is worded with its match, and that line and a quick
    /// add's, which hold no time, end with the time where one was said.
    static func line(of record: Record, said understood: Understood? = nil) -> String {
        switch record {
        case .reading(let reading):
            return EventText.spoken(reading)
        case .event(let event):
            let line = EventText.spoken(event)
            guard case .intake(let intake) = understood else { return line }
            let time = intake.time == nil ? "" : ", \(EventText.time(event.time))"
            if let match = intake.match {
                return MealText.spoken(match, carbohydrate: Int(event.value ?? 0)) + time
            }
            return event.mark == HandEntry.quickAdd && event.food != nil ? line + time : line
        }
    }
}

private extension Record {
    /// The request that gives such a record, by its name in the description.
    nonisolated var request: String {
        switch self {
        case .reading: "glucose"
        case .event(let event) where event.type == .insulin: "dose"
        case .event(let event) where event.type == .intake: event.detail[IntakeKey.spoken] == nil ? "carbohydrate" : "food"
        case .event(let event): event.type.rawValue
        }
    }

    nonisolated var ref: RecordRef {
        switch self {
        case .event(let event): .event(event.id)
        case .reading(let reading): .reading(reading.seq)
        }
    }

    /// The value, kind and time a kept request holds of the record.
    nonisolated var stored: SpokenRequestRecord.Stored {
        switch self {
        case .event(let event): .init(value: event.value, kind: event.kind, time: event.time)
        case .reading(let reading): .init(value: reading.value, kind: reading.kind, time: reading.time)
        }
    }
}

private extension SpokenRequest {
    /// The request's name in the description.
    nonisolated var name: String {
        switch self {
        case .dose: "dose"
        case .food: "food"
        case .carbohydrate: "carbohydrate"
        case .glucose: "glucose"
        case .activity: "activity"
        }
    }
}

private extension Missing {
    /// The value asked for, by its name in the description.
    nonisolated var value: String {
        switch self {
        case .units: "units"
        case .kind, .activityKind: "kind"
        case .glucose: "value"
        case .time: "time"
        case .whichFood, .amount, .whichQuickAdd: "food"
        case .carbohydrate: "grams"
        }
    }
}

private extension Understood {
    /// The request's name in the description, for a log line.
    nonisolated var request: String {
        switch self {
        case .dose: "dose"
        case .intake(let intake): intake.spoken == nil ? "carbohydrate" : "food"
        case .glucose: "glucose"
        case .activity: "activity"
        }
    }

    /// The food the lookup matched, for a kept request.
    nonisolated var matched: SpokenRequestRecord.Matched? {
        guard case .intake(let intake) = self, let match = intake.match else { return nil }
        return .init(
            food: match.food, source: match.source.name, sourceKind: match.source.kind.rawValue, grams: match.amount?.grams,
            amountSaid: match.amount?.isStated ?? false
        )
    }
}
