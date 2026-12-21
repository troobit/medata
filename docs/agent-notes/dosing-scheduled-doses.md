# Dosing: scheduled doses, the clock, the store and the matcher

How the `Scheduled doses` phase of `specs/dosing/tasks.md` (tasks 10 and 11) is built, and what is not obvious from the code. Source: `Packages/MedataKit/Sources/Dosing/ScheduledDoses.swift`; tests: `Tests/DosingTests/ScheduleClockTests.swift`, `ScheduledDoseStoreTests.swift`, `ScheduleMatcherTests.swift`, with `ScheduleFixture.swift`.

## The clock

- `ScheduleClock` builds three due instants with `Calendar.date(from:)`: the local day before the instant's, its own and the day after. `latestDue` is the last at or before the instant, `nextDue` the first after it.
- On the day the clock goes forward, a time it skips is due an hour on (01:30 in Dublin on 2027-03-28 is due at 02:30 local). On the day it goes back, a repeated time is due once, the first time. Both are what `Calendar.date(from:)` gives; the tests fix them.
- `outstanding` needs `effectiveFrom` to be set: a schedule that was never switched on has none. The due instant must be strictly after `effectiveFrom`, so a schedule switched on at its own minute waits a day.
- `ScheduleClock.outstanding` knows only the schedule. A link row can also mark an occurrence logged; `ScheduledDoseStore.outstanding(at:in:)` checks both and is what a card or a reminder reads.

## The store

- `ScheduledDoseStore(storage:log:settings:defaults:now:zone:afterChange:)`. It needs `Storage` because `EventLog`'s own is internal to Records. The clock is used by `add` and `update` to set `effectiveFrom`; `log` takes its instant as a parameter.
- The seeds are written in `init` when the key is absent. `MedataApp` makes a store at launch for the export row, so the seeds are stored at first launch.
- The value is a JSON string with sorted keys and dates as milliseconds since 1970; that string is the export row. Stored doses that cannot be decoded read as none and are not written over until the next change.
- `update` takes `effectiveFrom` and `loggedThrough` from the stored dose, never from the caller's copy, which can be older than a log. It sets `effectiveFrom` when the dose is switched on or its time changes, also while off. A change of units or kind leaves an outstanding occurrence as it is.
- `add` and `update` refuse units outside `HandEntry.units` and a minute outside 0 to 1439 with `ScheduledDoseError.outOfRange`. `update` of an unknown identity throws `.notFound`; `delete` of one does nothing.
- `log` reads the schedules inside the write transaction and takes the writer lock only after the commit, so the lock and the database are never held together.
- `link(_:to:in:)` and `markLogged(_:)` are internal: `InsulinDoseSaver` and `confirm` (task 13) call them for a dose that logs an occurrence. `markLogged` never lowers `loggedThrough`.
- `isLinked` reads `insulin_schedule_link` by `schedule_id` and `due`, which has no index. The table has one row per logged scheduled dose.
- `InsulinKind` is `Codable` (in Records) because `ScheduledDose` stores it.
- `afterChange` is an initialiser parameter, and `notifying(_:)` gives the same store with another one (`dosing-reminders.md`). It runs after `add`, `update`, `delete` and a `log` that wrote; not after one that threw or returned false.

## The matcher

- `ScheduleMatcher.match(dose:schedules:now:zone:)` takes `ScheduleMatcher.Dose` (identity, kind, time). It has no units, so they cannot be compared.
- Candidates per schedule: the outstanding occurrence, and the next due instant after `now` unless `loggedThrough` reaches it. It reads no link rows; the saver checks the database before it writes.
- Both windows are judged on the dose's time against each candidate, so a dose entered after a due time and backdated to more than 60 minutes and up to 6 hours before it is asked about for the outstanding occurrence. The design's table says `.ask` is for "a next due instant"; requirement 11.10's "next due time" is read as the next after the dose's time.
- With an occurrence outstanding and the same schedule's next due within 60 minutes, both qualify and the nearer (the coming one) is logged.
- Of two candidates equally near, the earlier due is chosen, then the lower schedule identity.

## Tests

- `ScheduleFixture` is `@MainActor` because `DeveloperMode.init` is; its clock, zone and change count are `Box` values the store's closures read.
- The forced failure is a trigger: `CREATE TRIGGER … BEFORE INSERT ON insulin_schedule_link BEGIN SELECT RAISE(ABORT, 'forced'); END`. The table stays readable, so `outstanding` can be checked afterwards.
- `utc(day, hour, minute)` counts from 2027-01-15, when Dublin is on UTC. `schedule(…)` makes a dose with `effectiveFrom` at that midnight.
