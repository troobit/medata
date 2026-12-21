# Dosing: reminders for scheduled doses

How the `Reminders` phase of `specs/dosing/tasks.md` (tasks 15 and 16) is built, and what is not obvious from the code. Package: `Packages/MedataKit/Sources/Dosing/Reminders.swift`; tests: `Tests/DosingTests/ReminderPlanTests.swift`, `ReminderSchedulerTests.swift`. App: `Medata/App/ReminderDelegate.swift`, `MedataApp.startReminders`; test: `MedataTests/ReminderDelegateTests.swift`.

## The plan

- `ReminderPlan.make` is pure and reads only the schedules, so it knows an occurrence is logged from `loggedThrough` alone. `ReminderScheduler` drops the reminders of an occurrence that only a link row marks logged.
- "The next `days` occurrences not logged" is read as `days` occurrences after skipping a logged one, so a schedule whose coming occurrence was logged early still has `days` of them.
- "Covers the days of 12.6" is a statement about time, not occurrences: every reminder due within `days × 24 h` of `now` is in the plan. With four outstanding occurrences and 12 repeats the uncut plan has 73 reminders and the cut drops the last of tomorrow's, all of them more than 24 hours away. `thePlanNeverExceeds64AndCoversTheDaysForEverySchedule` checks the time window.
- On the day the clock goes forward a schedule can have `repeats + 2` reminders inside one 24-hour window, so the cut could then drop one reminder of the last covered day. Not handled.
- A schedule that is on with no `effectiveFrom` has no reminders, as it has no outstanding occurrence. The store never stores one.
- The due day in the identifier is the occurrence's, so a repeat after midnight keeps the day before; `fire` holds the day it fires on.

## The scheduler

- `NotificationCentre` uses `UNNotificationRequest` for pending requests, so the tests read the real content and trigger. Delivered notifications cross as request identifiers, because `UNNotification` has no public initialiser. `UNUserNotificationCenter`'s own async methods satisfy the rest of the protocol.
- A pending request matches a planned reminder by identifier, title and the five fire components. A change of a schedule's units, kind or time keeps identifiers and is re-added; adding under a pending identifier replaces it.
- A delivered notification stays only while its identifier starts with the prefix of an occurrence `ScheduledDoseStore.outstanding(at:in:)` returns. Anything else delivered is removed, since dosing is the only user of notifications.
- Refreshes run one at a time through `SerialQueue`, each reading the state as it starts, so the last one asked for decides. `Log` on a notification awaits its own refresh.
- `refresh` does not read the permission. With access not given, each add fails and one `reminder_add_failed` line is logged per refresh.
- `requestPermissionIfUndetermined` refreshes after a grant, because the requests added by the switch-on that led to it failed. `permission()` gives the state for the settings page.
- A failed read of the outstanding occurrences logs `reminder_refresh_failed` and changes nothing.

## The store and the after-change closure

- The scheduler needs the store, and the store's after-change closure is the scheduler's refresh. `ScheduledDoseStore.notifying(_:)` returns the same store with another closure; both copies write under one lock. `MedataApp` makes the store, then the scheduler, then the notifying copy, which is the one the app uses.
- The app's closure starts a `Task` for the refresh, so a save does not wait for it.

## Actions

- `ReminderActions.handle` takes a `ReminderResponse` (action, schedule, due day), since a `UNNotificationResponse` cannot be made in a test. The delegate builds it from the action identifier and the request's `userInfo`.
- The occurrence is the schedule's time as it stands on the notification's due day in the current zone. After a change of the schedule's time it is not the outstanding one and `Log` writes nothing.
- `Log` refreshes whenever the write did not throw, also where nothing was written, which removes an ended occurrence's notification. For a schedule that is gone it only refreshes.
- `Adjust` hands the occurrence over without checking that it is outstanding; the insulin sheet and the saver deal with one that is not (`dosing-insulin-sheet.md`).
- `Adjust` and the tap are closures because the router and `EntryPrefill` are the app's. `ReminderDelegate.actions(scheduler:router:prefill:)` makes them and is what the app test drives.

## The app

- `ReminderDelegate` is main-actor isolated (the target's default) and implements the `async` delegate methods.
- `willPresent` returns banner, list and sound, so a reminder that comes due with the app open is shown (12.1). The design does not mention it.
- With no database there is no scheduler and no delegate: `Log` then writes nothing and the pending reminders stand (12.5).
- `startReminders` refreshes at launch and after every change of the insulin settings, not only the interval and repeat count. The scene's `.active` phase refreshes too.
- Nothing calls `requestPermissionIfUndetermined` yet; the insulin settings page (task 19) does when a scheduled dose is switched on.
- Under `MEDATA_NOW` the plan is made at the fixed instant, so UI tests schedule nothing that fires.

## Tests

- `FakeCentre` keeps its state in `Locked`, an `NSLock` wrapper, because `UNNotificationRequest` is not `Sendable` and cannot be returned out of a `Mutex`.
- Notification content, requests, calendar triggers and categories can be made under `swift test` on macOS; only `UNUserNotificationCenter.current()` needs an app.
- Not covered by any test: delivery by the system, the background launch for `Log`, and `Adjust` from a cold start. They are in the design's list of checks on the phone.
