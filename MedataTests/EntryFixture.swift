import Dosing
import FoodLookup
import Foundation
import GRDB
@testable import Medata
@testable import MedataKit
import Platform
import Records
import Synchronization
import Training
import Voice

/// A database, presets and a clock of the test's own, for the entry sheet's models.
@MainActor
final class EntryFixture {
    /// 2027-01-15 08:00:00 UTC.
    nonisolated static let start = Date(timeIntervalSince1970: 1_800_000_000)

    nonisolated final class Clock: Sendable {
        private let time = Mutex(EntryFixture.start)
        var now: Date {
            get { time.withLock { $0 } }
            set { time.withLock { $0 = newValue } }
        }
    }

    let clock = Clock()
    let storage: Storage
    let log: EventLog
    let presets: Presets
    /// Reads the test's own insulin settings, and has no glucose.
    let dose: DoseContextLoader
    let settings: InsulinSettingsStore
    let schedules: ScheduledDoseStore
    let deletion: RecordDeletion
    let journal: VoiceJournal
    let voiceSettings: VoiceSettings.Store
    let developerMode: DeveloperMode
    let requests: SpokenRequestStore
    private let directory = FileManager.default.temporaryDirectory.appending(path: "EntryTests-\(UUID())")
    private let suite = "EntryTests-\(UUID())"

    init() throws {
        storage = try Storage(directory: directory, schema: Schema.all)
        log = EventLog(storage: storage)
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        presets = Presets(defaults: defaults)
        journal = VoiceJournal(defaults: defaults)
        voiceSettings = VoiceSettings.Store(defaults: defaults)
        settings = InsulinSettingsStore(defaults: defaults)
        dose = DoseContextLoader(log: log, sources: DoseSources { _, _ in nil }, settings: settings)
        schedules = ScheduledDoseStore(storage: storage, log: log, settings: settings, defaults: defaults, now: { [clock] in clock.now })
        developerMode = DeveloperMode(defaults: defaults)
        let requests = SpokenRequestStore(storage: storage, developerMode: developerMode)
        self.requests = requests
        deletion = RecordDeletion(
            storage: storage, log: log, artefacts: ArtefactStore(directory: directory),
            developerMode: developerMode, exportDirectory: directory.appending(path: "export"), cleanUpRequests: { requests.cleanUp() }
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    var services: EntryServices {
        let clock = clock
        return EntryServices(database: storage.database, log: log, presets: presets, dose: dose, schedules: schedules, now: { clock.now })
    }

    func resolver(lookup: (any FoodLookingUp)? = nil) -> VoiceResolver {
        let clock = clock
        return VoiceResolver(lookup: lookup, presets: presets, settings: voiceSettings, now: { clock.now })
    }

    /// Voice over this database, as the app makes it, with `lookup` in place of its food lookup.
    func voice(lookup: (any FoodLookingUp)? = nil, log: Log = Log(category: "voice")) -> VoiceServices {
        let parts = VoiceServices.Parts(
            entry: services, deletion: deletion,
            voice: VoiceParts(settings: voiceSettings, journal: journal, resolver: resolver(lookup: lookup)),
            requests: requests
        )
        return VoiceServices(log: log) { parts }
    }

    /// The files of `developer/spoken/`.
    func keptRequests() throws -> [SpokenRequestRecord] {
        let folder = storage.developer.appending(path: "spoken")
        return try ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .map { try SpokenRequestRecord(json: Data(contentsOf: $0)) }.sorted { $0.request < $1.request }
    }

    /// Every stored event of a type, oldest first.
    func events(_ type: EventType) throws -> [Event] {
        try storage.database.read { db in
            try log.events(in: [RecordStream(rawValue: type.rawValue)], from: .distantPast, to: .distantFuture, in: db)
        }
    }

    func readings() throws -> [Reading] {
        try storage.database.read { try log.readings(kind: nil, from: .distantPast, to: .distantFuture, in: $0) }
    }

    @discardableResult
    func insert(_ draft: EventDraft) throws -> Event {
        try storage.database.write { try log.insert(draft, in: $0) }
    }

    /// Makes every later deletion of an event throw.
    func refuseDeletes() throws {
        try storage.database.writeWithoutTransaction { db in
            try db.execute(sql: "CREATE TEMP TRIGGER refuse BEFORE DELETE ON event BEGIN SELECT RAISE(ABORT, 'refused'); END")
        }
    }

    /// Makes every later write throw, as a full disk or a locked device would.
    func breakWrites() throws {
        try storage.database.close()
    }
}

extension NumberEntry {
    /// Types the digits of `keys`, one key each.
    mutating func type(keys: String) {
        keys.compactMap(\.wholeNumberValue).forEach { type($0) }
    }
}
