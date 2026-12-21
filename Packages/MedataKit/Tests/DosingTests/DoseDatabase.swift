import Foundation
import GRDB
import Platform
import Records
import Synchronization
import Testing
@testable import Dosing

/// A database, insulin settings and a stub `DoseSources` of the test's own, for the loader and
/// the suggested-dose model. Events are written through an `EventLog` whose zone is 330 minutes
/// east of UTC unless a test names another.
final class DoseDatabase {
    /// 2027-01-15 08:00:00 UTC, a whole second, so times a whole number of milliseconds from it
    /// are stored as themselves.
    static let reference = Date(timeIntervalSince1970: 1_800_000_000)
    static let offset = 330

    /// What the stub `currentGlucose` answers, and how often it was asked. Each load asks once.
    final class Glucose: Sendable {
        private struct State {
            var reading: GlucoseReading?
            var fails = false
            var asked: [Date] = []
        }

        private let state = Mutex(State())

        var reading: GlucoseReading? {
            get { state.withLock { $0.reading } }
            set { state.withLock { $0.reading = newValue } }
        }

        /// Makes every read throw.
        var fails: Bool {
            get { state.withLock { $0.fails } }
            set { state.withLock { $0.fails = newValue } }
        }

        /// The instants current glucose was asked for, in order.
        var asked: [Date] { state.withLock { $0.asked } }

        func current(at instant: Date) throws -> GlucoseReading? {
            try state.withLock { state in
                state.asked.append(instant)
                if state.fails { throw CocoaError(.fileReadCorruptFile) }
                return state.reading
            }
        }
    }

    let storage: Storage
    let log: EventLog
    let settings: InsulinSettingsStore
    let glucose = Glucose()
    private let directory = FileManager.default.temporaryDirectory.appending(path: "DoseTests-\(UUID())")
    private let suite = "DoseTests-\(UUID())"

    init() throws {
        storage = try Storage(directory: directory, schema: [EventLog.schema, DosingSchema.create])
        log = EventLog(storage: storage) { Self.zone(Self.offset) }
        settings = InsulinSettingsStore(defaults: try #require(UserDefaults(suiteName: suite)))
    }

    deinit {
        try? storage.database.close()
        try? FileManager.default.removeItem(at: directory)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    static func zone(_ minutes: Int) -> TimeZone {
        TimeZone(secondsFromGMT: minutes * 60) ?? .gmt
    }

    var loader: DoseContextLoader {
        let glucose = glucose
        return DoseContextLoader(sources: DoseSources { _, instant in try glucose.current(at: instant) }, log: log, settings: settings)
    }

    func load(at reference: LocalInstant) throws -> DoseContext {
        let loader = loader
        return try storage.database.read { try loader.load($0, reference: reference) }
    }

    /// Writes one event `minutes` and `milliseconds` from the reference instant.
    @discardableResult
    func insert(
        _ type: EventType, minutes: Double, milliseconds: Double = 0, value: Double? = 5, kind: String? = nil, log: EventLog? = nil
    ) throws -> UUID {
        let time = Self.reference + minutes * 60 + milliseconds / 1000
        let draft = EventDraft(type: type, time: time, value: value, kind: kind ?? (type == .insulin ? "bolus" : nil))
        return try storage.database.write { try (log ?? self.log).insert(draft, in: $0).id }
    }

    func delete(_ id: UUID) throws {
        try storage.database.write { try $0.execute(sql: "DELETE FROM event WHERE id = ?", arguments: [id.uuidString]) }
    }

    /// How many rows the writer has ever changed.
    func changes() throws -> Int {
        try storage.database.writeWithoutTransaction { $0.totalChangesCount }
    }
}

/// Waits until `condition` holds, for up to five seconds.
@MainActor
func eventually(_ condition: () throws -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<500 {
        if try condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("the condition never held", sourceLocation: sourceLocation)
}
