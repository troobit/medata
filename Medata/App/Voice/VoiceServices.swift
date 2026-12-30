import Dosing
import FoodLookup
import Foundation
import MedataKit
import Platform
import Records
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
    enum Route: String, Sendable {
        /// A shortcut's run arrives as Siri's does.
        case siri, dictation
    }

    var route: Route
    var received: [String: Detail.Value]
}

enum VoiceError: Error {
    /// The phone has not been unlocked since it restarted, so the database cannot be opened.
    case noData
}

/// What Siri's tools work through. It holds no rule of its own: a record is written by what the entry
/// sheet writes through, and removed by what Records deletes through. Made once, in `MedataApp.init`.
final class VoiceServices {
    /// What it works over, once the database is open.
    struct Parts {
        let entry: EntryServices
        let deletion: RecordDeletion
        let voice: VoiceParts
    }

    private let open: () -> Parts?
    private let log: Log

    /// `open` is called for each request, as a tool can run in a launch whose first try to open the database failed.
    init(log: Log = Log(category: "voice"), open: @escaping () -> Parts?) {
        self.log = log
        self.open = open
    }

    convenience init(access: DataAccess) {
        self.init { access.open().map { Parts(entry: $0.entry, deletion: $0.deletion, voice: $0.voice) } }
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
            let recorded = try await write(understood, through: parts.entry)
            parts.voice.journal.add(recorded.ref)
            log.info("voice.recorded", request)
            return recorded
        } catch {
            log.error("voice.failed", request)
            throw error
        }
    }

    private func write(_ understood: Understood, through entry: EntryServices) async throws -> Recorded {
        let now = entry.now()
        if case .dose(let units, let kind, let time) = understood {
            let (event, outcome) = try await InsulinDoseSaver(schedules: entry.schedules)
                .write(NewInsulinDose(units: units, kind: kind, time: time ?? now), opening: nil, adjust: nil)
            let question: ScheduleQuestion? = if case .ask(let question) = outcome { question } else { nil }
            return Recorded(ref: .event(event.id), line: EventText.spoken(event), question: question)
        }
        let draft: EntryDraft = switch try understood.draft(product: entry.product, now: now) {
        case .event(let draft): .event(draft)
        case .reading(let draft): .reading(draft)
        }
        let record = try await entry.write(draft, replacing: nil)
        return Recorded(ref: record.ref, line: line(record, of: understood), question: nil)
    }

    /// The stored record in words. A food's and a quick add's line leave out the time, which is
    /// added where it was said (Q35).
    private func line(_ record: Record, of understood: Understood) -> String {
        guard case .event(let event) = record, case .intake(let intake) = understood, intake.spoken != nil else { return record.spoken }
        let line = intake.match.map { MealText.spoken($0, carbohydrate: Int(event.value ?? 0)) } ?? record.spoken
        return intake.time == nil ? line : "\(line), \(EventText.time(event.time))"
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
        let removed = if let record { try await parts.deletion.delete(record.scope) > 0 } else { false }
        parts.voice.journal.remove(ref)
        guard let record, removed else { return nil }
        log.info("voice.undone")
        return Recorded(ref: ref, line: record.spoken, question: nil)
    }

    private func parts() throws -> Parts {
        guard let parts = open() else { throw VoiceError.noData }
        return parts
    }
}

extension EntryServices {
    /// The stored record; nil where it is no longer there. A reading of a glucose source is none of
    /// voice's: a new database numbers its readings from 1 again, and the journal outlives the old one.
    fileprivate func record(_ ref: RecordRef) async throws -> Record? {
        let log = log
        return try await database.read { db in
            switch ref {
            case .event(let id): try log.event(id, in: db).map(Record.event)
            case .reading(let seq): try log.reading(seq, in: db).flatMap { $0.isEditable ? .reading($0) : nil }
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

    fileprivate nonisolated var spoken: String {
        switch self {
        case .event(let event): EventText.spoken(event)
        case .reading(let reading): EventText.spoken(reading)
        }
    }
}
