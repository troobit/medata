import Foundation
import GRDB
import Platform

/// A glucose reading below the target range, of either provenance.
public struct LowReading: Equatable, Sendable {
    /// The reading's `seq`.
    public var seq: Int64
    public var time: Date

    public init(seq: Int64, time: Date) {
        self.seq = seq
        self.time = time
    }
}

/// A low with no carbohydrate recorded for it, which Home asks about (dosing section 15).
public struct UnansweredLow: Equatable, Sendable {
    /// The `seq` of its first reading.
    public var firstReading: Int64
    /// Its first reading's time, which is the low's.
    public var time: Date
    public var lastReading: Date

    public init(firstReading: Int64, time: Date, lastReading: Date) {
        self.firstReading = firstReading
        self.time = time
        self.lastReading = lastReading
    }

    /// The time carbohydrate is entered at from the low's line (15.3). This is the one place it is chosen.
    public var entryTime: Date { time }
}

/// Finds the lows to ask about from what is stored. Nothing about a low is stored but the choice to
/// dismiss it, so an edit, a deletion or another lower bound is followed by looking again (15.6).
public enum Lows {
    /// Readings this far apart, in milliseconds, are two lows.
    private static let gap: Int64 = 60 * 60_000
    /// Food up to this long after the last reading answers a low, and a low is not asked about sooner
    /// than this after it began (15.1, 15.2).
    private static let halfHour: Int64 = 30 * 60_000
    /// How long after it began a low is asked about.
    private static let day: Int64 = 24 * 60 * 60_000

    /// The low to show at `now`: the latest of those that began from 30 minutes to 24 hours before, if it
    /// is not answered and not dismissed, and otherwise nil. An earlier low does not take its place (15.2).
    /// `readings` are those below the target range's lower bound, and `dismissals` the times of the
    /// `noeat` choices. The readings of the 25 hours before `now` are enough: a low that began before
    /// them has a reading in the first of those hours, which is already too long ago.
    public static func find(readings: [LowReading], carbohydrate: [CarbohydrateEvent], dismissals: [Date], now: Date) -> UnansweredLow? {
        var lows: [UnansweredLow] = []
        for reading in readings.sorted(by: { ($0.time, $0.seq) < ($1.time, $1.seq) }) {
            if let last = lows.last, reading.time.milliseconds - last.lastReading.milliseconds < gap {
                lows[lows.count - 1].lastReading = reading.time
            } else {
                lows.append(UnansweredLow(firstReading: reading.seq, time: reading.time, lastReading: reading.time))
            }
        }
        // An intake of 0 g is alcohol alone, and no treatment.
        let eaten = carbohydrate.filter { $0.kind == .meal || $0.grams ?? 0 > 0 }.map(\.time.instant.milliseconds)
        let dismissed = dismissals.map(\.milliseconds)
        guard let low = lows.last(where: { halfHour...day ~= now.milliseconds - $0.time.milliseconds }) else { return nil }
        let (first, last) = (low.time.milliseconds, low.lastReading.milliseconds)
        return eaten.contains { first...last + halfHour ~= $0 } || dismissed.contains { first...last ~= $0 } ? nil : low
    }
}

/// The `noeat` choices: one row for each, holding the time of its low's first reading and going with
/// that reading (15.4).
public struct LowDismissals: Sendable {
    private let storage: Storage

    public init(storage: Storage) {
        self.storage = storage
    }

    /// Stores the choice on the low's first reading, with the time that reading has. Where the
    /// reading has been deleted there is no low left, and nothing is stored.
    public func dismiss(_ low: UnansweredLow) async throws {
        try await storage.database.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO low_dismissal (reading_seq, time) SELECT seq, time FROM reading WHERE seq = ?",
                arguments: [low.firstReading]
            )
        }
    }

    /// The time of each choice.
    func times(_ db: Database) throws -> [Date] {
        try Int64.fetchAll(db, sql: "SELECT time FROM low_dismissal ORDER BY time").map { Date(milliseconds: $0) }
    }
}
