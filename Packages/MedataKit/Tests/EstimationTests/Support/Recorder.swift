import Synchronization

/// A list several tasks can add to, for the log lines and the events a test reads back.
final class Recorder<Element: Sendable>: Sendable {
    private let held = Mutex<[Element]>([])

    func add(_ element: Element) {
        held.withLock { $0.append(element) }
    }

    var all: [Element] {
        held.withLock { $0 }
    }
}
