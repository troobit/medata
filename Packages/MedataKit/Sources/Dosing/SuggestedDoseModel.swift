import Foundation
import GRDB
import Observation
import Platform

/// The model behind every dose pill (6.1, 6.2, 6.5, 6.6). It observes the one read of
/// `DoseContextLoader` and listens to the insulin settings, so `working` is the dose as the
/// records and settings stand; it writes nothing (1.7).
@MainActor @Observable public final class SuggestedDoseModel {
    public enum Reference: Sendable {
        /// The moment of calculation in the device's zone: the meal review, a new entry and a
        /// correction. The subject keeps the time its form shows (decision Q24).
        case present
        /// A record's own time with its stored offset: meal detail and an edited intake.
        case at(LocalInstant)
    }

    /// The meal or intake the dose is for, set by the page as its total or time changes; nil is
    /// a correction. Setting it recalculates on the context already read.
    public var subject: Subject? {
        didSet { calculate() }
    }

    /// Nil where there is no suggested dose, and no pill is drawn (6.2): the subject's total is
    /// absent, nothing has been read yet, or the read threw.
    public private(set) var working: DoseWorking?
    /// The sum of the boluses within 45 minutes either side of the reference instant, nil with
    /// none (6.5). Meal detail shows it.
    public private(set) var given: Int?

    @ObservationIgnored private let database: DatabasePool
    @ObservationIgnored private let loader: DoseContextLoader
    @ObservationIgnored private let reference: Reference
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let zone: @Sendable () -> TimeZone
    @ObservationIgnored private let log: Log
    @ObservationIgnored private var context: DoseContext?
    /// Counts the observations started, so a value from one that was replaced is dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var observing: Task<Void, Never>?
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private var ticking: Task<Void, Never>?

    /// `now` and `zone` give the present moment and the device's zone for `.present`.
    public init(
        storage: Storage, loader: DoseContextLoader, reference: Reference,
        now: @escaping @Sendable () -> Date = { .now }, zone: @escaping @Sendable () -> TimeZone = { .current },
        log: Log = Log(category: "dosing")
    ) {
        database = storage.database
        self.loader = loader
        self.reference = reference
        self.now = now
        self.zone = zone
        self.log = log
        observe()

        let changes = loader.settings.changes()
        listening = Task { [weak self] in
            for await _ in changes {
                self?.observe()
            }
        }
        guard case .present = reference else { return }
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                let seconds = now().timeIntervalSince1970
                try? await Task.sleep(for: .seconds(60 - seconds.truncatingRemainder(dividingBy: 60)))
                guard !Task.isCancelled, let model = self else { return }
                model.tick()
            }
        }
    }

    isolated deinit {
        observing?.cancel()
        listening?.cancel()
        ticking?.cancel()
    }

    /// The minute has turned. With `.present` the reference instant moves on, so the curve
    /// advances and the reading current at the new instant is read.
    func tick() {
        guard case .present = reference else { return }
        observe()
    }

    /// Starts the observation of the read, in place of any earlier one. Each value it delivers,
    /// the first included, is the context at the reference instant as it then is.
    private func observe() {
        observing?.cancel()
        generation += 1
        let (generation, loader, reference, now, zone) = (generation, loader, reference, now, zone)
        let observation = ValueObservation.tracking { db in
            let start = ContinuousClock.now
            let context = switch reference {
            case .present: try loader.load(db, reference: LocalInstant(now(), in: zone()))
            case .at(let instant): try loader.load(db, reference: instant)
            }
            return Read(context: context, duration: ContinuousClock.now - start)
        }
        let database = database
        observing = Task { [weak self] in
            do {
                for try await read in observation.values(in: database) {
                    self?.take(read, generation)
                }
            } catch {
                self?.fail(generation)
            }
        }
    }

    /// One read of the context and how long it took.
    private struct Read: Sendable {
        var context: DoseContext
        var duration: Duration
    }

    /// Takes a read, calculates on it and logs how long the two took together (6.6).
    private func take(_ read: Read, _ generation: Int) {
        guard generation == self.generation else { return }
        let start = ContinuousClock.now
        let context = read.context
        self.context = context
        let near = context.boluses.filter {
            abs($0.time.instant.timeIntervalSince(context.reference.instant)) <= DoseCalculator.pairing * 60
        }
        given = near.isEmpty ? nil : near.reduce(0) { $0 + $1.units }
        calculate()
        log.info(DosingLog.doseRead(read.duration + (ContinuousClock.now - start)))
    }

    /// The read threw: no dose is shown, and the log says so with no value.
    private func fail(_ generation: Int) {
        guard generation == self.generation else { return }
        context = nil
        given = nil
        working = nil
        log.error("dose_read_failed")
    }

    private func calculate() {
        working = context.flatMap { DoseCalculator.calculate($0.inputs(subject: subject)) }
    }
}
