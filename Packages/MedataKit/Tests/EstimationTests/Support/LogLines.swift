import Platform
import Synchronization

/// The lines written through `log`, in order, as well as to the system log.
final class LogLines: Sendable {
    private let recorded = Mutex<[String]>([])

    /// A `Capture` log whose lines are kept here.
    var log: Log {
        Log(category: "Capture") { _, line in
            self.recorded.withLock { $0.append(line) }
        }
    }

    var all: [String] {
        recorded.withLock { $0 }
    }
}
