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

/// Holds what waits at it until the test opens it. Cancelling the task that waits does not let it past.
final class Gate: Sendable {
    /// What is waiting; nothing once the gate is open.
    private let waiting = Mutex<[CheckedContinuation<Void, Never>]?>([])

    func pass() async {
        await withCheckedContinuation { continuation in
            let held = waiting.withLock { waiting in
                waiting?.append(continuation)
                return waiting != nil
            }
            if !held { continuation.resume() }
        }
    }

    func open() {
        let held = waiting.withLock { waiting in
            defer { waiting = nil }
            return waiting ?? []
        }
        held.forEach { $0.resume() }
    }
}
