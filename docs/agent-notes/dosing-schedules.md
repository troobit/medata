# Dosing: scheduled doses

A scheduled dose is one the user takes at the same time every day, such as a basal dose at 21:00. This note covers how the doses are stored, which *occurrence* (one due time of one dose) is *outstanding* (due, and not yet logged, dismissed or overtaken by the next; [dosing 11.4](../../specs/dosing/requirements.md#11.4)), and how a dose recorded by hand is matched to one. Source: `Packages/MedataKit/Sources/Dosing/ScheduledDoses.swift`; tests: `ScheduleClockTests`, `ScheduledDoseStoreTests`, `ScheduleMatcherTests`. The rules are [dosing, Scheduled doses](../../specs/dosing/requirements.md#11-scheduled-doses).

The doses are in `UserDefaults`, each with `loggedThrough`, the instant up to which its occurrences are done with; a logged dose also has a row in `insulin_schedule_link`.

Numbers such as 12.5 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/dosing/decision_log.md).

## Reading the schedules

- `all()` is what the user set, for the settings page. `all(in: db)` is for anything that asks whether an occurrence is outstanding (`ScheduleClock`, `ScheduleMatcher`, the reminder plan, Home's card): it raises `loggedThrough` to the latest `due` in `insulin_schedule_link`. `log` commits the dose and its link first and writes `loggedThrough` after, so an app that stops between them has only the link.
- `all(in:)` runs in the caller's read, so a `ValueObservation` over it follows the link table. It does not follow `UserDefaults`; `changes()` does.
- Each read-and-store of the doses holds `ScheduledDoseStore.writing`, one `Mutex` for every store in the process, so a log from a reminder and an edit on the settings page cannot each store over the other. `afterChange` runs after the lock is released. `all()` takes the lock only to write the starting doses; `seeded()` is the same read for code that already holds it, since the `Mutex` is not recursive.
- `effectiveFrom` and `loggedThrough` are internal. `update` takes the time, units, kind and switch from the caller's copy and never those two, so a copy read before a log cannot take the log back. A new time sets `effectiveFrom` and clears `loggedThrough` (Q58).
- A dose that is on with no `effectiveFrom` counts as on from always. The store never writes one; JSON given by hand can.

## Occurrences

- `loggedThrough` covers every occurrence up to that instant. A dose logged early for 19:30 and then moved to 19:00 the same day is not due at 19:00: the new time clears the stored value and `all(in:)` puts the link row's back. One dismissed early has no link row and is due at 19:00. So is one logged early whose insulin dose was then deleted.
- The due time is worked out on the clock of the zone the phone is in now. After flying west in the morning, the evening before's time falls later than it did, and is a later instant than the one logged, so a card can show for a dose already taken. This follows from an occurrence being its due instant and from nothing detecting a zone change (Q33).
- `Calendar.date(bySettingHour:minute:second:of:)` gives the first instant after a skipped time and the first of a repeated one, also in zones that change their clock at midnight.

## The occurrence Home shows

- `ScheduleClock.shown` is the one rule for the card, and `log` and the `adjust` step of `InsulinDoseSaver` check through it (`dose(loggable:)`), so what the card offers is what can be written.
- `latest` counts every dose that is on, a logged one included. That is what keeps an earlier occurrence, still outstanding, from taking the place of a later one that was logged or dismissed.
- An outstanding occurrence stands before one to come, of the same dose too. With 19:30 of the day before not logged and nothing due since, the card at 18:00 is still that one, and it reads `19:30` as today's would. `Log` then logs the day before's, and the card for today's comes up in its place.
- An occurrence that is shown stays shown or outstanding until it is logged, dismissed, or its dose comes due again or changes: those due before it have been logged or dismissed. So `Adjust` on a coming one still logs it when the sheet is saved after its time.
- The two hours are elapsed time, also over a clock change.

## Logging and dismissing

- `log(_:at:)` uses the instant it is given both as the dose's time and as the present for `outstanding` and `shown`.
- `dismiss` raises `loggedThrough` and nothing else, so nothing tells a dismissed occurrence from a logged one but the missing link row. The reminders need no code of their own for it.
- It runs `afterChange` only where something was written: not on false, and not on a throw, so the reminders stand (12.5).
- `EntryError.outOfRange` is thrown for a fifth dose as for a value outside its range.

## Matching

- The matcher needs `now` as well as the dose's time: the outstanding occurrence is judged at `now`, the hour and six-hour limits against the dose's time.
- It looks at one outstanding and one coming occurrence of each schedule. A dose entered for an occurrence that has already ended matches nothing.
- Of two occurrences as near the dose's time, the earlier due is taken, then the lower schedule identity. The link is stored, so the order of the schedules must not decide it.
- `Event` has no public initialiser, so `ScheduleMatcherTests` imports `Records` with `@testable`.
