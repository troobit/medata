import Foundation
import Platform

/// What is told of each attempt once its result is on screen, and of each meal recorded from
/// one. Training's collectors conform.
public protocol AttemptObserver: Sendable {
    func attemptFinished(_ record: AttemptRecord) throws
    func mealRecorded(attempt: UUID) throws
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
