import Foundation
import Platform

/// What is told of each attempt: its input before anything runs, each stage as it starts, and its
/// end; and of each meal recorded from one. Training's collectors conform.
public protocol AttemptObserver: Sendable {
    /// Awaited before the model host or a model is asked.
    func attemptStarted(_ input: CaptureInput, context: AttemptContext) async throws
    /// Comes before the stage runs. `stage` is as the log names it, the remote request's `remote`.
    func started(_ stage: String, attempt: UUID) throws
    /// The attempt ended with no result: its surface closed. It then has no `attemptFinished`.
    func attemptCancelled(attempt: UUID) throws
    /// The result is on screen.
    func attemptFinished(_ record: AttemptRecord) throws
    func mealRecorded(attempt: UUID) throws
}

/// For an observer of what an attempt came to alone.
extension AttemptObserver {
    public func attemptStarted(_ input: CaptureInput, context: AttemptContext) async {}
    public func started(_ stage: String, attempt: UUID) {}
    public func attemptCancelled(attempt: UUID) {}
}

/// The observers of a build. A throw from one is logged and dropped, so collecting can never
/// fail a capture.
public struct AttemptObservers: Sendable {
    private let observers: [any AttemptObserver]
    private let log: Log

    public init(_ observers: [any AttemptObserver] = [], log: Log = Log(category: "Capture")) {
        self.observers = observers
        self.log = log
    }

    public func attemptStarted(_ input: CaptureInput, context: AttemptContext) async {
        for observer in observers {
            do {
                try await observer.attemptStarted(input, context: context)
            } catch {
                log.error("observer.failed", .id(input.attempt))
            }
        }
    }

    public func started(_ stage: String, attempt: UUID) {
        each(attempt) { try $0.started(stage, attempt: attempt) }
    }

    public func attemptCancelled(attempt: UUID) {
        each(attempt) { try $0.attemptCancelled(attempt: attempt) }
    }

    public func attemptFinished(_ record: AttemptRecord) {
        each(record.input.attempt) { try $0.attemptFinished(record) }
    }

    public func mealRecorded(attempt: UUID) {
        each(attempt) { try $0.mealRecorded(attempt: attempt) }
    }

    private func each(_ attempt: UUID, _ tell: (any AttemptObserver) throws -> Void) {
        for observer in observers {
            do {
                try tell(observer)
            } catch {
                log.error("observer.failed", .id(attempt))
            }
        }
    }
}
