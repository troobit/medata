import Foundation
import GRDB
import Observation
import Platform

/// The suggested dose behind one dose pill, kept as the records, the settings and the clock have
/// it (dosing 1.7, 6.6). It writes nothing. A page runs `observe` while it shows the pill.
@MainActor
@Observable
public final class SuggestedDoseModel {
    /// The instant a dose is worked out for (dosing section 1).
    public enum Reference: Equatable, Sendable {
        /// Now, in the device's zone: the meal review, a new entry and a correction.
        case present
        /// A record's own time with its stored offset: meal detail and an edited intake.
        case at(LocalInstant)
    }

    /// What the dose is for, set by the page as its total or its time changes; nil is a correction.
    /// Setting it works the dose out again from what was last read, with no read of its own.
    public var subject: Subject? {
        didSet { calculate() }
    }
    /// The dose with its working. Nil, and no pill, while the subject has no total (1.3) and while
    /// the records cannot be read.
    public private(set) var working: DoseWorking?
    /// The boluses within 45 minutes of the reference, either side, added up; nil with none (6.5).
    public private(set) var given: Int?

    /// What was last read, with no subject.
    @ObservationIgnored private var inputs: DoseInputs?
    @ObservationIgnored private var following: Task<Void, Never>?
    private let database: any DatabaseReader
    private let loader: DoseContextLoader
    private let reference: Reference
    private let now: @Sendable () -> Date
    private let zone: @Sendable () -> TimeZone
    private let sleep: @Sendable (Duration) async throws -> Void
    private let log: Log

    public init(
        database: any DatabaseReader, loader: DoseContextLoader, reference: Reference, now: @escaping @Sendable () -> Date = { .now },
        zone: @escaping @Sendable () -> TimeZone = { .current },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }, log: Log = Log(category: "dosing")
    ) {
        self.database = database
        self.loader = loader
        self.reference = reference
        self.now = now
        self.zone = zone
        self.sleep = sleep
        self.log = log
    }

    /// Keeps the dose current until its task is cancelled: at each change of a record it reads, at
    /// each change of a setting, and for the present at the start of each minute.
    public func observe() async {
        // Taken before the first read, so no change falls between the two.
        let changes = loader.settings.changes()
        follow()
        defer { following?.cancel() }
        await withTaskGroup { group in
            group.addTask { for await _ in changes { await self.follow() } }
            if reference == .present {
                group.addTask { await self.followTheClock() }
            }
        }
    }

    // MARK: Private

    /// Follows the read from now on, in place of the one followed before. Starting again is how a
    /// change of setting or of the time is read: the newest read is then always the last to arrive.
    private func follow() {
        following?.cancel()
        let observation = ValueObservation.tracking { [loader, reference, now, zone] db in
            try loader.load(db, reference: reference.instant(now: now, zone: zone))
        }
        following = Task { [weak self, database, log] in
            do {
                for try await inputs in observation.values(in: database) {
                    guard !Task.isCancelled else { return }
                    self?.take(inputs)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.take(nil)
                let error = error as NSError
                log.error("dose_read_failed", .code("\(error.domain).\(error.code)"))
            }
        }
    }

    private func followTheClock() async {
        while !Task.isCancelled {
            let intoMinute = now().milliseconds % 60_000
            guard (try? await sleep(.milliseconds(60_000 - intoMinute))) != nil else { return }
            follow()
        }
    }

    private func take(_ inputs: DoseInputs?) {
        self.inputs = inputs
        given = inputs.flatMap { inputs in
            let beside = inputs.boluses.filter { DoseCalculator.isBeside($0.time, inputs.reference) }
            return beside.isEmpty ? nil : beside.reduce(0) { $0 + $1.units }
        }
        calculate()
    }

    private func calculate() {
        working = inputs.flatMap { inputs in
            var inputs = inputs
            inputs.subject = subject
            // The present is the moment of the calculation, which can be later than the read.
            inputs.reference = reference.instant(now: now, zone: zone)
            return DoseCalculator.calculate(inputs)
        }
    }
}

private extension SuggestedDoseModel.Reference {
    func instant(now: () -> Date, zone: () -> TimeZone) -> LocalInstant {
        switch self {
        case .present: LocalInstant(now(), in: zone())
        case .at(let instant): instant
        }
    }
}
