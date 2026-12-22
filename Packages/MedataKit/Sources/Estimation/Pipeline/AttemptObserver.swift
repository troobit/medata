import Foundation
import Platform

/// Told about each attempt after its result is on screen, and about each meal recorded. Training's
/// collectors conform (estimation design, Observers).
public protocol AttemptObserver: Sendable {
    func attemptFinished(_ record: AttemptRecord) throws
    func mealRecorded(attempt: UUID) throws
}

/// The observers the capture surface tells. A throw from one is logged and dropped, so nothing they
/// do can change or fail an estimate (product rule 14).
public struct AttemptObservers: Sendable {
    let observers: [any AttemptObserver]
    let log: Log

    public init(_ observers: [any AttemptObserver], log: Log = Log(category: "Capture")) {
        self.observers = observers
        self.log = log
    }

    public func attemptFinished(_ record: AttemptRecord) {
        for observer in observers {
            do {
                try observer.attemptFinished(record)
            } catch {
                log.error("observer.failed", .id(record.input.attempt), .code("attemptFinished"))
            }
        }
    }

    public func mealRecorded(attempt: UUID) {
        for observer in observers {
            do {
                try observer.mealRecorded(attempt: attempt)
            } catch {
                log.error("observer.failed", .id(attempt), .code("mealRecorded"))
            }
        }
    }
}
