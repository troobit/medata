import BackgroundTasks
import Foundation
import Glucose
import Platform

/// The background refresh task that fetches from LibreLinkUp with the app not open (glucose 5.3):
/// `BGTaskScheduler` behind the source's `RefreshScheduler`, and the task's handler.
struct GlucoseRefresh: RefreshScheduler {
    private let log = Log(category: "glucose")

    /// Registers the task's handler, which runs `refresh`. The system requires this before the app
    /// finishes launching, so it is called from `MedataApp.init`, once, on every launch, the ones
    /// that open no database included: a launch for a pending task must find its handler.
    static func register(_ refresh: @escaping @Sendable () async -> Void) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: LibreLinkUpSource.refreshTask, using: nil) { task in
            // `BGTask` is not declared `Sendable`; it is used here only to say the work is done.
            nonisolated(unsafe) let task = task
            let work = Task {
                await refresh()
                task.setTaskCompleted(success: true)
            }
            // Out of time: the request in flight is cancelled, which ends the refresh.
            task.expirationHandler = { work.cancel() }
        }
    }

    func schedule(earliest: Date) {
        let request = BGAppRefreshTaskRequest(identifier: LibreLinkUpSource.refreshTask)
        request.earliestBeginDate = earliest
        BGTaskScheduler.shared.submitTaskRequest(request) { [log] error in
            // The simulator, and a phone with Background App Refresh off, refuse the request.
            guard let error = error as NSError? else { return }
            log.error("refresh_not_scheduled", .code("\(error.domain).\(error.code)"))
        }
    }

    func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: LibreLinkUpSource.refreshTask)
    }
}
