import Platform
import Synchronization
import Testing

/// The lines logged through `log`, in order (glucose task 19).
final class LogLines: Sendable {
    private let recorded = Mutex<[(level: Log.Level, line: String)]>([])

    /// A `glucose` log whose lines are kept here as well as written to the system log.
    var log: Log {
        Log(category: "glucose") { level, line in
            self.recorded.withLock { $0.append((level, line)) }
        }
    }

    /// Every line, at any level.
    var all: [String] {
        recorded.withLock { $0.map(\.line) }
    }

    /// The lines of `event` logged at `info`, in order.
    func info(_ event: String) -> [String] {
        recorded.withLock { $0 }
            .filter { $0.level == .info && ($0.line == "event=\(event)" || $0.line.hasPrefix("event=\(event) ")) }
            .map(\.line)
    }

    /// Records an issue for each line that holds anything but an event and `count`, `ms`, `flag`
    /// and `code` fields: such a line can carry no reading, no time of a reading and no account
    /// detail (platform 2.5).
    func expectLogFieldsOnly(sourceLocation: SourceLocation = #_sourceLocation) {
        for line in all {
            let fieldsOnly = line.wholeMatch(of: #/event=[a-z_]+( (count|ms)=-?[0-9]+| flag=(true|false)| code=[A-Za-z0-9_.]+)*/#) != nil
            #expect(fieldsOnly, "\(line)", sourceLocation: sourceLocation)
        }
    }
}
