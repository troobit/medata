# Dosing: reminders

Each scheduled dose that is on has notifications: one when it is due and repeats while it is outstanding, with `Log` and `Adjust` on the notification itself. `ReminderPlan` works out which notifications there should be, `ReminderScheduler` makes the system's match. Package: `Packages/MedataKit/Sources/Dosing/Reminders.swift`; tests: `ReminderPlanTests`, `ReminderSchedulerTests`. App: `Medata/App/ReminderDelegate.swift` and the wiring in `AppData.init` and `MedataApp.init`; tests: `MedataTests/ReminderActionsTests`. The rules are [dosing, Reminders](../../specs/dosing/requirements.md#12-reminders).

An *occurrence* is one due time of a scheduled dose; it is *outstanding* from then until it is logged, dismissed or overtaken by the next ([dosing-schedules.md](dosing-schedules.md)).

Numbers such as 12.6 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/dosing/decision_log.md).

## The plan

- `ReminderPlan.make` is pure. The `days` of 12.6 are counted from the first occurrence that is not logged; the reminders left of the outstanding occurrence come on top. The total can then pass 64, so the plan is cut to the first 64 by fire time, which never cuts into those days.
- A dose with no `effectiveFrom` has been on from always, so yesterday's occurrence is outstanding and its reminders come first in the plan. A test that means "switched on this morning" passes `from:`.
- The identifier holds the due day, not the day the reminder fires: a repeat of a 23:45 dose fires on the next day.
- `ScheduleClock.day(of:zone:)` and `occurrence(of:on:zone:)` go from a due instant to its local day and back.

## Keeping the system's notifications in step

- An identifier is the same after a change of units, time or interval, so `refresh` compares the whole reminder (`PlannedReminder(request)`) and not only the identifier. `add` replaces a pending request that has the same one.
- The notifications held are read before the clock is. The other way round, a reminder delivered in between would be taken for one of an ended occurrence and removed.
- `ReminderScheduler` runs one refresh after another. Two at once could leave the older plan applied last.
- `AppData` makes two `ScheduledDoseStore`s over the same data: the scheduler's, which is only read, and the app's, whose `afterChange` calls the scheduler.
- Insulin settings are followed as a whole: `run` refreshes after a change of any of them, and a refresh with nothing to change writes nothing.
- The system refuses every `add` until the user has allowed notifications, so `requestPermissionIfUndetermined` refreshes again after the answer. Until then, and while permission is denied, each refresh logs `event=reminder_add_failed` with the size of the plan.

## Actions

- `ReminderActions.handle` returns after its own `refresh`, and only then is the system told the response is done; the app can be suspended at that point. The refresh that `afterChange` starts is not waited for by anyone.
- `Adjust` on an occurrence that has ended still opens the sheet on the scheduled dose; a save is then matched like any other dose.
- `ReminderDelegate` uses the completion-handler forms of the delegate methods and calls the handler on the main thread. `UNNotificationRequest` and `UNNotificationResponse` are not `Sendable`, so the response is read into a `ReminderResponse` first.
- With the app open iOS drops a notification unless `willPresent` asks for it (Q51).
- Reminders are time-sensitive (12.7, Q53): `interruptionLevel` on the content, and `com.apple.developer.usernotifications.time-sensitive` in `Config/Medata.entitlements`. Without the entitlement the system delivers them as ordinary ones, with no error. One comes through a Focus only while that Focus allows time-sensitive notifications for Medata; whether a banner stays until dismissed is the user's Banner Style setting, which an app cannot set.
- `Log` before the first unlock after a restart cannot open the database and writes nothing. The delegate makes `ReminderActions` for each response through `DataAccess.open()` ([platform-services.md](platform-services.md), Start-up), so `Log` on a later reminder writes once the phone has been unlocked.

## Log lines

- Every `dosing` line is a factory of `DosingLog` (`DosingLog.swift`), so platform 2.5 is checked in one place: `DosingLogTests` renders each and allows only counts, durations, identities and codes. A new line goes there and into that test's list. `Log.info(_:)` and `Log.error(_:)` take a `LogLine`. The app's `EntryServices` uses the public `DosingLog.failed`. Category `dosing`: `reminders_refreshed pending= delivered_removed=` at the end of each refresh, `reminder_action action= written=` for each response, `notification_permission_requested`, and `occurrence_logged schedule=`, which `ScheduledDoseStore.setLogged` writes for a log of any origin. A `Log` that throws has the error's `code=` in its `reminder_action` line and is followed by no refresh.
- `pending` is the size of the plan less the requests refused, not a count read back from the system.

## Checking against the system

- `UNUserNotificationCenter.current()` stops a process that is not an app, so package tests use the fake centre in `ReminderSchedulerTests`.
- `MEDATA_NOTIFICATIONS` gives a Debug build a centre whose user refuses: `denied`, or `ask` where they have not been asked. The UI tests use it so that no request of the system's covers the app.
- On the simulator a UI test can do the whole path: allow the request in `com.apple.springboard`, terminate the app, find the banner with `springboard.descendants(matching: .any)` by its label, press it for a second and tap `Log` or `Adjust`. A due time is a whole minute, so each step waits up to a minute. The system starts the app for `Log` without the test's launch environment, so `MEDATA_DIRECTORY` and `MEDATA_NOW` do not reach it.
