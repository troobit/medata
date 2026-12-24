import Foundation

extension Process {
    /// Starts the program and gives the wait for its end, which can be called more than once.
    ///
    /// `waitUntilExit` waits through the run loop of the thread it is called on. On a task's thread
    /// it has gone on waiting for a program that had ended.
    func start() throws -> () -> Void {
        let ended = DispatchSemaphore(value: 0)
        terminationHandler = { _ in ended.signal() }
        try run()
        return {
            ended.wait()
            ended.signal()
        }
    }
}
