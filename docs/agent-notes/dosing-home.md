# Dosing: what Home shows

What Home shows for dosing beneath the glucose header: a card for a scheduled dose that is due or coming, and one line for the latest low, if it has no carbohydrate recorded, asking what was eaten. Package: `Lows.swift`, `HomeDosing.swift` and `EachMinute.swift` in `Packages/MedataKit/Sources/Dosing/`, `HomeDosingTarget.swift` in `MedataKit`; tests: `LowsTests`, `HomeDosingTests`, `DoseSourcesTests`. App: `Medata/Pages/Home/ScheduledDoseCard.swift` and `LowLine.swift`; tests: `MedataUITests/HomeDosingTests`. The rules are [dosing 11](../../specs/dosing/requirements.md#11-scheduled-doses) and [15](../../specs/dosing/requirements.md#15-low-with-no-carbohydrate-recorded).

`noeat` is the user's answer that nothing was eaten for a low. An *occurrence* is one due time of a scheduled dose; which one the card shows is in [dosing-schedules.md](dosing-schedules.md).

Numbers such as 15.5 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/dosing/decision_log.md).

## HomeDosing

- One model for the app, made in `AppData` and put in the environment. It reads nothing until Home runs `observe()` in `.task`.
- One `ValueObservation` reads the link table, the latest dose of each kind, 25 hours of readings, meals and intakes, and the `noeat` rows. The schedules are in `UserDefaults`, so a change to them (`ScheduledDoseStore.changes()`) starts the observation again, as each minute does.
- `lowerBound` filters the readings in memory. A change of the target range needs no read, and glucose's settings cannot be read inside the database's fetch.
- `HomeDosing(schedules:glucose:)` in `MedataKit` follows `glucose.settings.target.lower` with `Observations`. Dosing does not import Glucose.
- `log` is `nonisolated`, so the write is off the main actor. The card goes when the observation reports the new link row, not when `log` returns. It goes in the same way for a dose saved on the insulin sheet or logged from a notification.
- `dismiss(_ occurrence:)` writes no row, so the card goes through `changes()`.
- `card` is replaced only at a change or a minute. `ScheduleClock.shown` changes with the clock only at whole minutes, so the card and what `log` accepts agree but for the moment before the minute's read.
- `eachMinute` is shared with `SuggestedDoseModel`; both take their `sleep` as a parameter, which `TestClock` drives.

## Lows

- A low is a run of readings below the bound with less than 60 minutes between neighbours, whatever their kind. A `bgl` of 3.2 alone is one.
- `Lows.find` and `HomeDosing.low` give one low or nil, as `card` does. Among the lows that began 30 minutes to 24 hours ago only the latest is looked at; if it is answered or dismissed the result is nil, and an earlier low does not take its place (Q59). A later low under 30 minutes old is not in the window, so the earlier one shows until then.
- Times are compared as whole milliseconds, as stored.
- A `noeat` row holds the time of the low's first reading as it was then, and answers any low that spans it. So it still holds when the target range moves and the run then starts earlier or ends later.

## The page

- Home is a `ScrollView` that bounces only when it overflows: a card, a line and the grid can be taller than the screen.
- The low's time goes to the preset list in `carried`, and `Enter amount` puts the time the list then shows back there (`RootTabs.setEntryTime`), since the amount form is a new page made from `carried`. A time the user changed on the list is so the amount form's too.
- The card's `Log` is a `SaveButton`, so it gives the success haptic when the dose is written (Q52). Nothing sounds or taps when the card or the low line appears, and `noeat` is a plain button (15.5).
- The card has `.id(card.occurrence)`. A `SaveButton` stays disabled after a write that returns, and without the identity the next occurrence's card would keep it.
- `HomePage.settling` disables the card for a second from a press of `Log` or `Dismiss` (Q57). The page holds it, since the card pressed and the one that follows are different views.
- `Log` and `Adjust` share a row. The card's padding makes half of it narrower than a grid column, so both are within a quick-entry button's size with no width set.
- The card's gear sets the Settings tab's navigation path, which `RootTabs` keeps and gives `SettingsPage` as a binding, and selects the tab.
- **The entry sheet's closure captures `carried` and `prefillsTaken` explicitly.** They are read nowhere else in `RootTabs.body`. Read only inside the closure, they do not make the body run again, and the sheet is presented with the closure of the pass before the prefill was taken: a preset list with no time.

## UI tests

- `MEDATA_SEED=low` writes readings below 3.9 from 04:10 to 04:20 and a basal dose sixteen and a half hours before now; with `MEDATA_NOW=2026-08-25T06:00` and a dose at 05:30 in `MEDATA_SCHEDULES`, Home shows the card and one line.
- XCTest's `doubleTap()` ends before the next dose's card is up, so it cannot show a second tap landing on it. The tests use `tap(withNumberOfTaps: 4, numberOfTouches: 1)`.
- The clock runs on from `MEDATA_NOW`, so a test that a dose at 08:01 has no card at 06:00 has a minute to look.
- The glucose header counts its age from the real clock, not `MEDATA_NOW`, so its age is wrong in these tests.
- The `home` seed holds an intake after its 3.2 `bgl`. Without one Home has a line for that low.
- Identifiers: `ScheduledDose`, `ScheduledDoseLast`, `ScheduledDoseLog`, `ScheduledDoseAdjust`, `ScheduledDoseSettings`, `ScheduledDoseDismiss`, `LowLine`, `LowNoeat`.
