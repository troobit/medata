import Foundation
import GRDB
import Observation
import Platform
import Records

/// The dates of `Delete by Date…` and the records they hold (records 10.4, 10.12).
@MainActor
@Observable
final class DeleteByDateModel {
    var from: Date {
        didSet {
            // The to date is no earlier than the from date.
            if to < from { to = from }
            recount()
        }
    }
    var to: Date {
        didSet { recount() }
    }
    /// What the dates hold, counted as they last changed; nil until that count returns.
    private(set) var counted: (scope: DeletionScope, count: Int)?
    private(set) var counting: Task<Void, Never>?

    private let database: any DatabaseReader
    private let eventLog: EventLog
    private let zone: () -> TimeZone
    private let log = Log(category: "records")

    init(database: any DatabaseReader, log: EventLog, now: Date = .now, zone: @escaping () -> TimeZone = { .current }) {
        self.database = database
        eventLog = log
        self.zone = zone
        from = now
        to = now
    }

    /// From the start of the first day to the start of the day after the last (1.6).
    var interval: DateInterval {
        let calendar = Calendar.medata(zone: zone())
        let start = calendar.startOfDay(for: from)
        let lastDay = calendar.startOfDay(for: max(from, to))
        return DateInterval(start: start, end: calendar.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay + 86_400)
    }

    /// Counts the records of the dates as they now stand; a count still in flight is cancelled.
    /// The page calls it as it appears, not the initialiser: the sheet's content is rebuilt at each
    /// render of Records, and a model made then is thrown away.
    func recount() {
        counting?.cancel()
        counted = nil
        let (eventLog, interval) = (eventLog, interval)
        counting = Task {
            let start = ContinuousClock.now
            do {
                let counted = try await database.read { db in
                    let scope = DeletionScope.dates(from: interval.start, to: interval.end, upTo: try eventLog.highWater(in: db))
                    return (scope, try eventLog.count(scope, in: db))
                }
                if !Task.isCancelled {
                    self.counted = counted
                    // The count's bound (10.12).
                    log.info("dates_counted", .ms(since: start), .count(counted.1))
                }
            } catch {
                let error = error as NSError
                log.error("count_failed", .code("\(error.domain).\(error.code)"))
            }
        }
    }
}
