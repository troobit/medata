import Foundation
import GRDB
import Platform

/// A glucose reading below the target range's lower bound: its identity and its time.
public struct LowReading: Equatable, Sendable {
    /// The reading's identity in the `reading` table.
    public var seq: Int64
    public var time: Date

    public init(seq: Int64, time: Date) {
        self.seq = seq
        self.time = time
    }
}

/// A low with no carbohydrate recorded for it, which Home asks about (15.2).
public struct UnansweredLow: Equatable, Identifiable, Sendable {
    /// The `seq` of the low's first reading, which a `noeat` choice is kept under (15.4).
    public var firstReading: Int64
    /// The time of its first reading.
    public var time: Date
    /// The time of its last reading.
    public var lastReading: Date
    /// The time the entry sheet opens with (15.3).
    public var entryTime: Date

    public var id: Int64 { firstReading }
}

/// Which lows Home asks about (section 15). Pure: the readings below the bound, the meals and
/// intakes, the `noeat` times and the clock are passed in.
public enum Lows {
    /// How far back the readings, meals, intakes and `noeat` rows are loaded: the 24 hours a
    /// low is shown for and the hour within which an earlier reading would belong to it.
    public static let period: TimeInterval = 25 * 60 * 60
    /// Readings this far apart or more are two lows.
    static let gap: TimeInterval = 60 * 60
    /// Food up to this long after a low's last reading answers it (15.1).
    public static let answerWindow: TimeInterval = 30 * 60
    /// A low is shown from this long after its time (15.2).
    static let shownAfter: TimeInterval = 30 * 60
    /// And until this long after it.
    static let shownFor: TimeInterval = 24 * 60 * 60

    /// The unanswered lows to show at `now`, latest first. `readings` are the ones below the
    /// lower bound, of either provenance, in any order.
    ///
    /// - A reading 60 minutes or more after the one before starts a new low.
    /// - A low is answered by a meal, or an intake above 0 g, timed from its time to 30 minutes
    ///   after its last reading (15.1).
    /// - It is dismissed by a `noeat` time from its time to its last reading (15.4).
    /// - It is shown from 30 minutes to 24 hours after its time. A low that began longer ago is
    ///   dropped, which covers a run that began before the readings passed in.
    public static func find(readings: [LowReading], carbohydrate: [CarbohydrateEvent], dismissals: [Date], now: Date) -> [UnansweredLow] {
        var lows: [UnansweredLow] = []
        for reading in readings.sorted(by: { ($0.time, $0.seq) < ($1.time, $1.seq) }) {
            if let last = lows.last, reading.time.timeIntervalSince(last.lastReading) < gap {
                lows[lows.count - 1].lastReading = reading.time
            } else {
                // The one place the default time of an entry made from the line is set (15.3).
                lows.append(UnansweredLow(firstReading: reading.seq, time: reading.time, lastReading: reading.time, entryTime: reading.time))
            }
        }
        let food = carbohydrate.filter { $0.kind == .meal || ($0.grams ?? 0) > 0 }.map(\.time.instant)
        return lows.filter { low in
            let age = now.timeIntervalSince(low.time)
            guard age >= shownAfter, age <= shownFor else { return false }
            let answered = food.contains { $0 >= low.time && $0 <= low.lastReading + answerWindow }
            let dismissed = dismissals.contains { $0 >= low.time && $0 <= low.lastReading }
            return !answered && !dismissed
        }
        .reversed()
    }
}

/// The `noeat` choices (15.4): one `low_dismissal` row each, keyed by the low's first reading and
/// holding that reading's time. A row goes with its reading by the table's cascade.
public struct NoEatStore: Sendable {
    private let storage: Storage

    public init(storage: Storage) {
        self.storage = storage
    }

    /// Keeps the choice for a low. A low already dismissed keeps its one row.
    public func dismiss(_ low: UnansweredLow) async throws {
        try await storage.database.write { db in
            try db.execute(
                sql: "INSERT OR IGNORE INTO low_dismissal (reading_seq, time) VALUES (?, ?)",
                arguments: [low.firstReading, Int64((low.time.timeIntervalSince1970 * 1000).rounded())]
            )
        }
    }

    /// The times of the choices made for lows that began at or after `from`.
    static func times(from: Date, in db: Database) throws -> [Date] {
        try Int64.fetchAll(
            db, sql: "SELECT time FROM low_dismissal WHERE time >= ? ORDER BY time",
            arguments: [Int64((from.timeIntervalSince1970 * 1000).rounded(.down))]
        )
        // Built as Records builds a stored time, so it equals the time of the reading it came from.
        .map { Date(timeIntervalSinceReferenceDate: Double($0 - 978_307_200_000) / 1000) }
    }
}
