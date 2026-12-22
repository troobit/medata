# Dosing: Home's scheduled-dose cards and low lines

`Sources/Dosing/Lows.swift`, `Sources/Dosing/HomeDosing.swift`, `Sources/MedataKit/HomeDosing+Glucose.swift`, and in the app `Pages/Home/ScheduledDoseCard.swift`, `Pages/Home/LowLine.swift` and `Shared/SettingsNavigation.swift`. Requirements 11.8 and section 15.

## Lows

- `Lows.find` is pure: readings already below the bound, the meals and intakes, the `noeat` times and `now`. It groups, then filters; a low that began more than 24 hours before `now` is dropped, which also covers a run cut off by the 25-hour load.
- `UnansweredLow.entryTime` is set in one line of `find`. The open question on the default time (design, Not yet designed, 15.3) changes that line only.
- `NoEatStore.dismiss` is `INSERT OR IGNORE` into `low_dismissal`, keyed by the first reading's `seq` with that reading's time. Dismissal is matched by time, not by `seq`, so it holds when a change of the lower bound regroups the readings.
- `NoEatStore.times` builds each `Date` the way Records builds a stored time (through the reference-date epoch), so a stored `noeat` time compares equal to its reading's time. Building it with `Date(timeIntervalSince1970:)` gives a value that can differ in the last bit and fall outside `low.time...low.lastReading`.

## HomeDosing

- One `ValueObservation` over one read gives both the cards and the lows. The clock and the zone are read inside the read, from the `ScheduledDoseStore` it is given; it has no clock of its own.
- The observation is started again on: a change of the scheduled doses (`ScheduledDoseStore.changes()`), a change of `lowerBound`, each whole minute, and the next due instant of a schedule that is on (`nextEvaluation`). A `generation` counter drops values from an observation that was replaced.
- The read loads `low_dismissal` before it returns early for no low readings, so the table is tracked and the first row is seen.
- `EventLog`'s reads end before their upper bound, so each upper bound is a millisecond after the instant meant.
- `hoursSinceLast` looks only at doses up to `now`; a dose timed later is not "last".
- `log` and `dismiss` are `nonisolated async`: the card's `SaveButton` awaits them and the card goes when the observation delivers, with no call from the page.
- `lowerBound` is nil until `follow(_:)` is called, and with nil there are no lows. `follow` re-registers `withObservationTracking` after each change; `onChange` runs before the value changes, so the new bound is read in a main-actor task.
- `ScheduledDoseStore.changes()` uses the same `Subscribers` type as `InsulinSettingsStore`. Its `announcing` both serialises writers and tells subscribers; copies of a store made by `notifying` share it.

## The app

- `HomePage` is a `ScrollView` (`.scrollBounceBehavior(.basedOnSize)`): four cards and a line do not fit one screen. The `HomePage` identifier is on the stack inside it.
- The card's third control sets `SettingsNavigation.path = [.insulin]` and selects the Settings tab. `SettingsPage`'s `NavigationStack` is bound to that path.
- The low line sets `EntryPrefill.time` and opens `.entry(.intake)`. A preset tapped there is stored at that time; `shouldOfferBolus` is false for it because the time is more than 45 minutes back, so no insulin sheet follows.
- `RootTabs`' entry sheet names `taken` in its content closure's capture list. Without it the sheet's content is first built with what was taken for the open before, and a prefill set just before `router.open` is missed.
- Neither element plays a sound or haptic or posts a notification when it appears, and the low line never does (15.5). The card's log control is a `SaveButton`, which gives the platform's success feedback when the dose is written; its `dismiss` does nothing on Home.

## Tests

- `LowsTests` and `HomeDosingTests` (package) use `ScheduleFixture`'s clock; `HomeDosingTests` calls `tick()` instead of waiting for a minute.
- `DoseSourcesTests` holds the test of `follow`.
- UI: `HomeDosingTests` runs at 17:30 on 25 August 2026 with the `lows` seed (readings of 3.1 and 3.3 at 04:10 and 04:15, a basal dose at 01:30) and `MEDATA_SCHEDULES`. It reads the database file with SQLite to check what was written.
- `HomeTests`' "only the glucose and the grid" check takes the number of low lines to expect: its seed's readings below the range are a low.
