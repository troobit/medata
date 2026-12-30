import Dosing
import FoodLookup
import Foundation
import MedataKit
import Navigation
import Platform
import Records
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
    /// A shortcut's run arrives as Siri's does.
    enum Route: String, Sendable {
        case siri, dictation
    }

    var route: Route
    /// The values or the text, as they arrived.
    var received: [String: Detail.Value]
}

nonisolated enum VoiceFailure: Error {
    /// The database cannot be opened, as before the first unlock after a restart.
    case noData
    /// A dose was saved and is not among the stored events.
    case notStored
}

/// What the tools work through (voice design, Writing through Siri). It holds no rule of its own: a record is
/// made by `Understood.draft`, written by the entry sheet's writers and removed by `RecordDeletion`.
@Observable final class VoiceServices {
    /// What the app's data gives voice once the database is open.
    struct Source {
        var entry: EntryServices
        var deletion: RecordDeletion
        var voice: VoiceData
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

    /// Writes the record, notes it, and reads its line back. A throw has written nothing.
    func record(_ understood: Understood, heard: Heard) async throws -> Recorded {
        log.info("voice.request", .code(understood.request), .named("route", .code(heard.route.rawValue)))
        do {
            let source = try source()
            let (record, question) = try await write(understood, through: source.entry)
            source.voice.journal.add(record.ref)
            log.info("voice.recorded", .code(understood.request))
            return Recorded(ref: record.ref, line: Self.line(of: record, said: understood), question: question)
        } catch {
            let error = error as NSError
            log.error("voice.failed", .code("\(error.domain).\(error.code)"))
            throw error
        }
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
        let log = source.entry.log
        let stored: Record? = try await source.entry.database.read { db in
            switch ref {
            case .event(let id): try log.event(id, in: db).map { .event($0) }
            case .reading(let seq): try log.reading(seq, in: db).map { .reading($0) }
            }
        }
        guard let stored else {
            source.voice.journal.remove(ref)
            return nil
        }
        switch stored {
        case .event(let event): try await source.deletion.delete(.rows(events: [event.seq], readings: []))
        case .reading(let reading): try await source.deletion.delete(.rows(events: [], readings: [reading.seq]))
        }
        source.voice.journal.remove(ref)
        self.log.info("voice.undone")
        return Recorded(ref: ref, line: Self.line(of: stored, said: nil), question: nil)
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
            // The saver gives no identity, so the dose is read back: the newest of that instant, units and kind.
            let log = entry.log
            let stored = try await entry.database.read { db in
                try log.events(in: [RecordStream(rawValue: EventType.insulin.rawValue)], from: dose.time, to: dose.time + 0.001, in: db)
                    .last { $0.value == Double(units) && $0.kind == kind.rawValue }
            }
            guard let stored else { throw VoiceFailure.notStored }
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
    private static func line(of record: Record, said understood: Understood?) -> String {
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
    nonisolated var ref: RecordRef {
        switch self {
        case .event(let event): .event(event.id)
        case .reading(let reading): .reading(reading.seq)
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
}
