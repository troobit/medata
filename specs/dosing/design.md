# Dosing — Design

## Overview

Dosing is one pure calculation with the stores and surfaces around it. The calculation takes a value holding every input and returns a value holding its whole working; everything that shows or keeps a dose (the pill, the working sheet, the insulin sheet's opening value, the snapshot) reads that one value. Around it sit the insulin settings, scheduled doses with their reminders, and the Home line for a low. Requirement numbers refer to [requirements.md](requirements.md); the project layout, storage, `SaveButton`, permissions, logging and test conventions are those of the [platform design](../platform/design.md).

## Architecture

### Module

The `Dosing` module of `MedataKit` depends on `Platform` and `Records`, and on GRDB for its tables. It makes no network request (1.6). It imports UserNotifications, which exists on iOS and macOS, so the module still builds for both.

| File in `Sources/Dosing/` | Holds | Criteria |
| --- | --- | --- |
| `Tenths.swift` | Fixed-point arithmetic in tenths, and the two rounding steps | 1.1, 1.2 |
| `Band.swift` | The four bands and the band of an instant | 2.1, 2.2 |
| `InsulinCurve.swift` | The fraction of a bolus remaining | 5.1, 5.2 |
| `DoseCalculator.swift` | `DoseInputs`, `DoseWorking`, `DoseRule.version` and `DoseCalculator.calculate`: the whole dose rule | sections 1 to 5, 14; 7.10, 7.11; 9.6 |
| `DoseContextLoader.swift` | The one read that fills `DoseInputs` from the database | 1.6, 1.7, 5.7 |
| `SuggestedDoseModel.swift` | The observable model behind every dose pill | 6.1, 6.2, 6.5, 6.6 |
| `WorkingLines.swift` | The working as lines of text | section 7 |
| `InsulinSettings.swift` | Setting types with their ranges, and `InsulinSettingsStore` | section 10; 2.4, 3.1, 3.3, 4.3, 12.2, 14.1 |
| `InsulinSheet.swift` | `InsulinSheetContext` and the opening-value table | section 8 |
| `InsulinDoseSaver.swift` | The one write for a new insulin dose, with its snapshot and schedule link | 9.1, 9.3, 11.5 to 11.7, 11.9 to 11.11 |
| `ScheduledDoses.swift` | `ScheduledDoseStore`, `ScheduleClock`, `ScheduleMatcher` | section 11, 13.2, 13.3 |
| `Reminders.swift` | `ReminderPlan`, `ReminderScheduler`, `ReminderActions` | section 12 |
| `Lows.swift` | `Lows.find` and the `noeat` store | section 15 |
| `HomeDosing.swift` | The observable model behind Home's card and lines | 11.8, 15.2, 15.6 |
| `DosingSchema.swift` | The module's schema function | 11.2, section 13 |

### Data that crosses module boundaries

`Dosing` cannot import `Glucose` or `Estimation`. `MedataKit` builds one `DoseSources` value at launch and passes it in; every type in it is Dosing's own.

```swift
public struct DoseSources: Sendable {
    /// Current glucose at an instant, of any age (glucose 8.1). Dosing applies its own 30-minute limit (4.1).
    public var currentGlucose: @Sendable (Database, Date) throws -> GlucoseReading?
}
```

It takes the `Database` of the read in progress, so one transaction sees one state of the records and a GRDB `ValueObservation` over that read tracks every table they touch. Values that need no transaction cross as plain values: the target range's lower bound is set on `HomeDosing` by `MedataKit`, and a meal's confidence tier and markers are handed to the pill and the working sheet by the page that shows them.

| Dosing needs | From | Form |
| --- | --- | --- |
| Insulin and activity events and glucose readings in a time window, each with its identity, time and stored zone offset ([records 1.7](../records/requirements.md#1.7)) | `Records` | Queries Dosing calls directly, each taking a `Database` |
| `HandEntry.insulin(units:kind:product:time:)` for the draft and `EventLog.insert(_:in:)` to write it inside the caller's transaction, returning the event | `Records` | Called by `InsulinDoseSaver` and `ScheduledDoseStore.log`; the saver passes the product name it reads from the insulin settings |
| The tables `event` (unique `id`) and `reading` (primary key `seq`), rows removed by SQL `DELETE` with foreign keys on; events read by type and time from an index | `Records` | Dosing's foreign keys and trigger (Data Models) |
| The entry sheet opened with a time, a schedule to adjust or a `no bolus recorded` subject | `Records` (the Entry page) | `EntryPrefill`, below |
| Current glucose at any instant ([glucose 8.1](../glucose/requirements.md#8.1)) | `Glucose`, through `MedataKit` | `DoseSources.currentGlucose` |
| The target range's lower bound ([glucose 9.1](../glucose/requirements.md#9.1)) | `Glucose`, through `MedataKit` | `HomeDosing.lowerBound`, set at launch and on every change |
| A meal's displayed total in whole grams, absent where the meal has none | `Records`: the meal event's `value`, which estimation keeps current | Read with the other events |
| A meal's tier and markers | `Estimation` | Parameters of `DosePill` and the working sheet, supplied by the review and meal detail pages |

### Pages and shared elements

Dosing adds no row to the platform's page inventory.

| Path in the app target | What | Criteria |
| --- | --- | --- |
| `Pages/Settings/Insulin/` | Insulin settings: one list, every value edited in place | section 10, 11.1, 12.2, 12.9, 14.1 |
| `Pages/DoseWorking/` | The working sheet, presented with `.pageSheet("doseWorking")` | section 7 |
| `Pages/Home/ScheduledDoseCard.swift`, `Pages/Home/LowLine.swift` | Dosing's two Home elements, placed by the Home page ([glucose 10.5](../glucose/requirements.md#10.5)) | 11.8, 15.2 to 15.5 |
| `Pages/Entry/InsulinFormModel.swift` | What the insulin form of the entry page opens with, and its save ([records 5.1](../records/requirements.md#5.1)) | section 8, 9.1, 11.6 |
| `Shared/Components/DosePill.swift` | The suggested dose, listed as shared in [components.md](../platform/visual/components.md) | 6.1, 6.3, 6.4, 6.7 |
| `Shared/Components/ScheduleQuestion.swift` | The `Is this your 19:30 basal?` alert, attached once to `RootTabs` | 11.10 |
| `Shared/EntryPrefill.swift` | What an in-app open of the entry sheet carries | 7.12, 11.6, 15.3 |

## Components and Interfaces

### Arithmetic

Every amount of insulin inside the calculation is a `Tenths`: an integer count of tenths of a unit. Settings and readings with one decimal place are stored and passed the same way, so no term is produced by binary floating point except the two sums over the curve.

```swift
public struct Tenths: Hashable, Comparable, Codable, Sendable { public var raw: Int }

/// n ÷ d to the nearest integer, half away from zero; d > 0.
func roundedQuotient(_ n: Int, _ d: Int) -> Int
/// A sum in units to tenths, half away from zero.
func tenths(_ units: Double) -> Tenths            // (units * 10).rounded(.toNearestOrAwayFromZero)
/// Non-negative tenths to whole units, half away from zero: (raw + 5) / 10.
func wholeUnits(_ t: Tenths) -> Int
```

| Term (1.1) | Tenths of a unit | Criteria |
| --- | --- | --- |
| Meal coverage | `roundedQuotient(grams × 100, ratio.raw)` | 2.3 |
| Activity reduction | `roundedQuotient(base.raw × percent, 100)`; `base` is meal coverage, or for a correction the glucose correction where positive, else 0 | 3.2, 3.4 |
| Glucose correction | `roundedQuotient((reading.raw − target.raw) × 10, sensitivity.raw)` | 4.2 |
| Insulin remaining | `tenths(Σ units × fraction)` | 5.4 |
| Carbohydrate not yet covered | `tenths(Σ needed × fraction)`, `needed` being that meal's or intake's own coverage less its own reduction, in tenths | 5.4 |

### Bands and the curve

```swift
public enum Band: String, CaseIterable, Codable, Sendable {
    case overnight, breakfast, lunch, dinner            // from 00:00, 06:00, 11:00, 16:00 (2.1)
    public init(_ at: LocalInstant)
    public var defaultRatio: Tenths                     // 10.0, 5.0, 10.0, 10.0 g/U (2.4)
}

public struct LocalInstant: Hashable, Codable, Sendable {
    public let instant: Date             // whole milliseconds, as records are stored
    public let utcOffsetMinutes: Int
}
```

The local hour is taken from the instant plus the offset, with no time-zone database. A stored record's `LocalInstant` carries the offset stored on its event; a new entry's and the present moment's carry the device's current offset at that instant (2.2).

```swift
public enum InsulinCurve {
    public static let peak = 75.0, duration = 360.0     // minutes
    public static func fractionRemaining(minutes t: Double) -> Double
}
```

`fractionRemaining` is 1 for `t ≤ 0`, 0 for `t ≥ 360`, and otherwise `1 − S(1 − a)((t² ÷ (τ · 360 · (1 − a)) − t ÷ τ − 1) · e^(−t ÷ τ) + 1)` with `τ = 75(1 − 75 ÷ 360) ÷ (1 − 2 · 75 ÷ 360)`, `a = 2τ ÷ 360` and `S = 1 ÷ (1 − a + (1 + a) · e^(−360 ÷ τ))` (5.1). The constants evaluate to `τ` = 101.786, `a` = 0.5655 and `S` = 2.0830. Its test asserts the six values of 5.2, each within 0.001:

| Minutes | 30 | 75 | 120 | 180 | 240 | 300 |
| --- | --- | --- | --- | --- | --- | --- |
| Fraction remaining | 0.930 | 0.694 | 0.450 | 0.208 | 0.073 | 0.014 |

### The calculation

```swift
public struct DoseInputs: Equatable, Codable, Sendable {
    public var subject: Subject?               // nil: a correction (1.3)
    public var reference: LocalInstant         // the reference instant
    public var settings: DoseSettings          // ratios, sensitivities, target, reductions, lookback, usual meal
    public var glucose: GlucoseReading?        // current glucose at the reference instant, any age
    public var boluses: [Bolus]                // id, time, units; basal doses are never loaded (5.3)
    public var carbohydrate: [CarbohydrateEvent]   // id, meal or intake, LocalInstant, grams or absent
    public var activities: [Activity]          // id, kind, LocalInstant
}
public struct Subject: Equatable, Codable, Sendable {
    public var id: UUID?                       // leaves it out of the other meals and intakes
    public var time: LocalInstant
    public var grams: Int?                     // nil: the total is absent
}

public enum DoseRule { public static let version = 1 }      // 9.6

public enum DoseCalculator {
    /// nil only where there is a subject and its total is absent (1.3).
    public static func calculate(_ inputs: DoseInputs) -> DoseWorking?
}
```

`calculate` reads nothing but its argument: no clock, no database, no locale, no earlier result (1.5, 1.6, 1.7, 5.7). The loader hands it supersets of events; every window, exclusion and rounding rule is applied inside it, so the dose rule is in this one file.

| Step | What `calculate` does | Criteria |
| --- | --- | --- |
| 0 | Returns nil where the subject's grams are absent. | 1.3 |
| 1 | Meal coverage from the subject's grams and the ratio of `Band(subject.time)`; a ratio the user has not set is the band's default and is flagged. None for a correction. | 2.2 to 2.4, 7.2 |
| 2 | Glucose correction from `glucose` where `0 ≤ reference − reading.time ≤ 30 min`, the target, and the sensitivity of `Band(reference)`. Each of the three that is missing is recorded as an absent input and the term is 0. | 4.1 to 4.4, 1.4, 7.6 |
| 3 | The greatest reduction among the kinds of the activities timed from `reference − lookback` to `reference`, both ends included; the activities whose kind has that percentage are kept, and none where it is 0. The term is that percentage of the base (Arithmetic), once. | 3.1 to 3.4, 7.4 |
| 4 | Insulin remaining over every bolus with `0 ≤ reference − time < 360 min`. | 5.3, 5.4 |
| 5 | Assumed intakes. Where the usual meal is set, for each bolus of step 4 whose local time of day (its own stored offset) is in the window, with no carbohydrate event within 45 minutes either side and not within 45 minutes of the subject's time: one assumed intake of the usual meal's grams at that bolus's time. | 5.5, 14.2 to 14.5 |
| 6 | Carbohydrate not yet covered over every carbohydrate event other than the subject (by identity), and every assumed intake, with grams above 0 and `0 ≤ reference − time < 360 min`. Each one's need is steps 1 and 3 run with its own time as the reference instant. | 5.4, 5.6 |
| 7 | `no bolus recorded` entries: each stored event of step 6 that has no bolus within 45 minutes either side. | 7.11 |
| 8 | `sum` = coverage − reduction + correction − remaining + uncovered, in tenths. `result = max(sum, 0)`, `removed = result − sum`, `suggested = wholeUnits(result)`. Nothing is limited before this step. | 1.2, 5.6, 7.5, 7.8 |

All intervals of 45 minutes are closed at both ends. An assumed intake exists only inside one call: nothing is written, it adds nothing to meal coverage, and a meal or intake stored later within 45 minutes of the bolus removes it at the next call (14.3, 14.5).

```swift
public struct DoseWorking: Equatable, Codable, Sendable {
    public var ruleVersion: Int
    public var subject: Subject?
    public var reference: LocalInstant
    public var coverage: Coverage?                 // grams, band, ratio, ratioIsDefault, units
    public var reduction: Reduction                // percent, lookbackHours, activities (id, kind, time), units
    public var correction: Correction              // reading (seq, value, time, provenance)?, target?, band, sensitivity?, absent: [AbsentInput], units
    public var remaining: Remaining                // items (bolus id, units, time, fraction), units
    public var uncovered: Uncovered                // items, units
    public var unbolused: [Unbolused]              // id, grams, time
    public var sum: Tenths                         // before the floor
    public var removed: Tenths                     // 0 unless the floor applied
    public var result: Tenths
    public var suggested: Int                      // whole units, not capped
}
public struct UncoveredItem: Equatable, Codable, Sendable {
    public var source: Source                      // .stored(id) or .assumed(bolus: id, units, time)
    public var grams: Int
    public var time: LocalInstant
    public var band: Band, ratio: Tenths, ratioIsDefault: Bool
    public var reductionPercent: Int
    public var needed: Tenths
    public var fraction: Double
}
public enum AbsentInput: String, Codable, Sendable { case target, sensitivity, reading }
```

The types of the terms and their items are nested in `DoseWorking`. It is the only output. The pill shows `suggested`; the working sheet renders it; the snapshot stores it. Because the five `units` fields are the values that were added, the lines always sum to `result` (7.1).

The worked table of [requirements section 1](requirements.md#1.1) is a test case, with this fixture: reference 07:30, in the breakfast band; subject 60 g at the reference; ratios unset, so breakfast is 5.0 g/U and overnight 10.0 g/U; breakfast sensitivity 2.5; target 6.0; a `cgm` reading of 9.5 at 07:25; run set to 10 per cent, and one run that ended at 06:30; one 20 g intake at 05:30, in the overnight band; one 4 U bolus at 05:30. The run ended after the intake, so the intake's own reduction is 0 and it needed 2.0 U.

| Step | Term | Tenths | Shown |
| --- | --- | --- | --- |
| 1 | Meal coverage | `roundedQuotient(60 × 100, 50)` = 120 | `12.0` |
| 2 | − Activity reduction | `roundedQuotient(120 × 10, 100)` = 12 | `1.2` |
| 3 | + Glucose correction | `roundedQuotient((95 − 60) × 10, 25)` = 14 | `1.4` |
| 4 | − Insulin remaining | `tenths(4 × 0.4498)` = 18 | `1.8` |
| 5 | + Carbohydrate not yet covered | `tenths(2.0 × 0.4498)` = 9 | `0.9` |
| 6 | Result | 120 − 12 + 14 − 18 + 9 = 113 | `11.3` |
| 7 | Suggested dose | `wholeUnits(113)` | `11 U` |

### Loading and showing a suggested dose

```swift
public struct DoseContextLoader: Sendable {
    public init(log: EventLog, sources: DoseSources, settings: InsulinSettingsStore = InsulinSettingsStore())
    /// Everything `DoseInputs` holds except the subject, which is nil, read in one transaction.
    public func load(_ db: Database, reference: LocalInstant) throws -> DoseInputs
}
```

The app makes one loader at launch and every reader of a dose shares it.

| Loaded | Window around the reference instant |
| --- | --- |
| Bolus doses | from 405 minutes before to 45 minutes after |
| Meals and intakes | from 405 minutes before to 45 minutes after |
| Activities | from 360 minutes plus the lookback before, to the instant |
| Current glucose | at the instant |
| Settings | as stored |

The windows are bounded, so the read does not grow with the number of events stored; it relies on Records' index over event type and time (6.6).

```swift
@MainActor @Observable public final class SuggestedDoseModel {
    public enum Reference { case present, at(LocalInstant) }    // present: review and new entry; at: meal detail and an edited intake
    public init(database: any DatabaseReader, loader: DoseContextLoader, reference: Reference)   // and the clock, zone and sleep, for tests
    public var subject: Subject?                 // set by the page as its total or time changes
    public private(set) var working: DoseWorking?
    public private(set) var given: Int?          // meal detail only (6.5)
    public func observe() async                  // run by the page while it shows the pill
}
```

- **Live (6.6, 1.7).** While `observe` runs, the model holds a `ValueObservation` over `load` and listens to `InsulinSettingsStore.changes()`. `working` is recalculated when either delivers (a record or a setting changed), when `subject` is set (no database read; the pure function runs on what was last read), and, for `.present`, at the start of each minute so the curve advances. A changed setting and a new minute start the observation again rather than reading beside it, so the newest read is always the last to arrive. It writes nothing.
- **A new entry's identity.** The amount form decides the identity its intake will be stored with before it is written and gives it to the subject. The stored intake reaches the observation before the sheet has closed, and would otherwise be counted as another meal.
- **Reference (Q20, Q24).** With `.present` the reference is the moment of calculation in the device's zone, while the subject keeps the time its form shows, so a backdated entry takes its ratio from the entered time. With `.at` the reference is the record's time with its stored offset.
- **Given (6.5).** `given` is the sum of the loaded boluses within 45 minutes either side of the reference, or nil with none.
- **No dose (6.2).** A nil `working` draws no pill.

`DosePill(units:tier:onTap:)` is a small glass-prominent button holding the `syringe` symbol and `N U`, tinted with the tier's confidence token or neutral with none (6.3, 6.4). `ConfidenceTier` is the app target's: a tier's name with its token. It keeps its own size (6.8): `TotalBlock` puts the markers beside the total where they fit there with the pill, and beneath the total where they do not. On the amount form the pill is beside the carbohydrate field; the preset editor, which shares that form, passes no dose and shows none. The four surfaces of 6.1 place it; meal detail adds `suggested` and `given N U` beside it. Its tap presents the working sheet with the `DoseWorking` it is showing and writes nothing (6.7).

### Working sheet

`WorkingLines.make(_ working: DoseWorking, zone: TimeZone, tier: String?, markers: [String]) -> [WorkingLine]` is pure; `tier` is the tier's name; times are formatted in `en_IE` in the device's current zone. Strings the requirements fix are used verbatim.

| Line | Shown | Content | Criteria |
| --- | --- | --- | --- |
| Meal coverage | there is a subject | grams, band, ratio, `default` where flagged, units | 7.1, 7.2 |
| Activity reduction | units not 0 | percentage, the kind and time of each kept activity, with the date of one that ended on another day, units | 7.4 |
| Glucose correction | units not 0 | reading, its time and provenance, target, band, sensitivity, units | 7.3 |
| Absent inputs | one each | `no target`, `no sensitivity`, `no reading in 30 min` | 7.6 |
| Insulin remaining | units not 0 | units, then one sub-line per bolus: units, time, fraction to three places | 7.13 |
| Carbohydrate not yet covered | units not 0 | units, then one sub-line per item: grams, ratio, any reduction, fraction; an assumed item's grams read `assumed usual meal 40 g · 6 U at 07:40` | 7.13, 7.10 |
| No bolus | one per `unbolused` entry | `no bolus recorded for 60 g at 13:05`; a button | 7.11, 7.12 |
| Removed | `removed` above 0 | the amount removed, as a term that raises the sum to 0 | 7.5 |
| Result | always | the terms with their signs, the result, the rounding: `12.0 − 1.4 = 10.6 → 11 U`, uncapped. The amount removed is one of the terms (`2.0 − 5.0 + 3.0 = 0.0 → 0 U`); with no second term the line is `3.5 → 4 U` | 7.1, 7.8 |
| Tier and markers | the page passed them | the tier's name and the meal's markers | 7.7 |

The sheet has no other text (7.9). Tapping a `no bolus recorded` line sets `EntryPrefill.insulin = .unbolused(id, time)`, calls `router.open(.entry(.insulin))` and closes the sheet (7.12). Where the form beneath holds a typed amount the router keeps it, and the insulin mode opens when that form closes ([platform 6.10](../platform/requirements.md#6.10), Q47).

### Insulin sheet

The insulin form is the Entry page's ([records 5.1](../records/requirements.md#5.1)); dosing supplies what it opens with and the write behind its save.

```swift
public struct InsulinSheetContext: Equatable, Sendable {
    public var adjust: ScheduledDose?            // the dose Adjust was chosen for
    public var line: DoseWorking?                // the unbolused subject's working, its own time as reference
    public var carbohydrate: DoseWorking?        // nil unless 8.3 holds
    public var correction: DoseWorking?
    public var lastUnits: [InsulinKind: Int]     // the stored dose with the latest time, per kind
    public var initialKind: InsulinKind          // bolus, or the schedule's kind (8.1)
    public func opening(for kind: InsulinKind, markers: [String], zone: TimeZone) -> Opening
}
public struct Opening: Equatable, Sendable {
    public var units: Int
    public var sourceLine: String
    public var working: DoseWorking?             // present for rows 2, 3 and 4: what a save snapshots
}
public func loadInsulinSheetContext(
    _ db: Database, loader: DoseContextLoader, schedules: ScheduledDoseStore, prefill: InsulinPrefill?, now: LocalInstant
) throws -> InsulinSheetContext
```

The context is loaded once, as the sheet opens (Q7). `carbohydrate` is set only where the stored meal or intake with the latest time is timed from 45 minutes before `now` to `now`, no bolus is timed after it, and its working with `now` as reference suggests 1 U or more (8.3). `opening` is the table of [section 8](requirements.md#8.2) as a pure function, first row that applies:

| Row | Applies | Units | Source line |
| --- | --- | --- | --- |
| 1 | `adjust` is set and `kind` is its schedule's | the schedule's | `scheduled basal` / `scheduled bolus` |
| 2 | `kind` is bolus and `line.suggested ≥ 1` | `min(suggested, 60)` | `for 60 g at 13:05` |
| 3 | `kind` is bolus and `carbohydrate` is set | `min(suggested, 60)` | `from 60 g at 5 g/U`, then the markers |
| 4 | `kind` is bolus and `correction.suggested ≥ 1` | `min(suggested, 60)` | `correction from 12.4`; `correction` where an input of the correction is absent (Q50) |
| 5 | `lastUnits[kind]` exists | that | `last bolus` / `last basal` |
| 6 | otherwise | 5 | `U` |

- **Kind switch (8.4).** The form calls `opening(for:)` again on a switch of kind until the user changes the value; from then it shows `U` and keeps the value. It still holds the last opening chosen, so a bolus is stored with the calculation the sheet offered, whatever units are saved (9.1).
- **Edit (8.5, 9.5).** A stored dose opens with no context and no source line, and is saved by Records' own edit; nothing in Dosing runs.
- **Correction pill (6.1).** While the form is a new dose, the kind is bolus, `carbohydrate` is nil and `correction` has no absent input, the form shows a `DosePill` fed by a `SuggestedDoseModel` with no subject and `.present`.
- **Opening by itself (8.6).** After `Record`, the amount form's save or a preset tap succeeds, the page calls `shouldOfferBolus(_ db:, loader:, subject: UUID, now:) -> Bool`, true where the subject is timed from 45 minutes before `now` to `now` and its working suggests 1 U or more. On true it clears its held-work flag and calls `router.open(.entry(.insulin))`, which the router runs as the surface closes. An edit of a stored intake does not call it. Dismissing the sheet writes nothing.

```swift
@Observable final class EntryPrefill { var time: Date?; var insulin: InsulinPrefill? }     // app target
public enum InsulinPrefill: Equatable, Sendable { case adjust(Occurrence), unbolused(subject: UUID, time: Date) }
```

`EntryPrefill` is one observable holder, in the environment. A caller sets it and then calls `router.open` (`EntryPrefill.open(_:through:)` does both for the insulin mode). `RootTabs` takes and clears it as the entry sheet is about to show, or as it changes while the insulin form is showing with nothing typed, and gives it to the page in `EntryConfiguration`, where only the mode it was set for reads it. Over an insulin form that holds typed input it waits for that form to close. A later link that replaces the waiting open clears it ([platform 6.10](../platform/requirements.md#6.10)).

### Saving a new insulin dose

```swift
public struct InsulinDoseSaver: Sendable {
    public init(schedules: ScheduledDoseStore)            // its database, event log, settings and clock are the saver's
    public func save(_ dose: NewInsulinDose, opening: Opening?, adjust: Occurrence?) async throws -> SaveOutcome
    /// `save`, with the stored event for a caller that goes on to name it (voice).
    public func write(_ dose: NewInsulinDose, opening: Opening?, adjust: Occurrence?) async throws -> (event: Event, outcome: SaveOutcome)
}
public enum SaveOutcome: Sendable { case saved, logged(Occurrence), ask(ScheduleQuestion) }
```

The Entry page's `SaveButton` calls `save` for every new insulin dose. It is one write transaction:

| Order | Step | Criteria |
| --- | --- | --- |
| 1 | `EventLog.insert` of `HandEntry.insulin` with the units, kind, time and the product name set for the kind. | [records 5.2](../records/requirements.md#5.2) |
| 2 | Where the kind is bolus and `opening.working` is present, insert the snapshot and its names. Where a record it names is not in the database, no snapshot is stored. | 9.1, 9.3, 13.4 |
| 3 | Where `adjust` is set and is outstanding or `shown`, log it: link row and `logged_through`. | 11.6 |
| 4 | Otherwise run `ScheduleMatcher`. A match under 11.9 is logged in this transaction; a candidate under 11.10 is returned as `.ask` and nothing is written for it. | 11.9, 11.10 |

A throw rolls the whole transaction back, so the occurrence stays outstanding and `SaveButton` shows `Couldn't save` (11.7). `ScheduledDoseStore` takes an `afterChange` closure, which the app sets to `ReminderScheduler.refresh`; the saver calls the same one, so the reminders are refreshed after a successful save.

### Scheduled doses

```swift
public struct ScheduledDose: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var minuteOfDay: Int          // 0 to 1439
    public var units: Int                // 1 to 60
    public var kind: InsulinKind
    public var isOn: Bool
    var effectiveFrom: Date?             // set when switched on or given a new time
    var loggedThrough: Date?             // due instant of the latest occurrence logged or dismissed
}
public struct Occurrence: Hashable, Codable, Sendable { public var schedule: UUID; public var due: Date }

public enum ScheduleClock {
    public static func latestDue(atOrBefore: Date, minuteOfDay: Int, zone: TimeZone) -> Date
    public static func nextDue(after: Date, minuteOfDay: Int, zone: TimeZone) -> Date
    public static func outstanding(_ s: ScheduledDose, now: Date, zone: TimeZone) -> Occurrence?
    public static func shown(_ doses: [ScheduledDose], now: Date, zone: TimeZone) -> Occurrence?   // the one Home shows (11.8)
}
```

There is no occurrence table. An occurrence is a schedule and a due instant, and whether one is outstanding is a pure function of the schedule row, the clock and the device's current zone, so it holds whether or not the app is running (11.3):

`outstanding` is the occurrence at `D = latestDue(atOrBefore: now)` where the schedule is on, `D > effectiveFrom`, and `loggedThrough` is nil or earlier than `D`; otherwise none.

| Rule | How it follows | Criteria |
| --- | --- | --- |
| First due at the next time after switch-on or a change of time | Both set `effectiveFrom` to that instant | 11.3 |
| Ends when the next comes due | `latestDue` moves on; at most one `D` per schedule | 11.4 |
| Ends on switch-off, delete or a new time | `isOn`, the row or `effectiveFrom` changes | 11.4, 13.3 |
| Ends when logged, and never returns | `loggedThrough = D`; only a change of time clears it, and that sets `effectiveFrom` past `D` | 11.4, 11.11 |
| Ends when dismissed, and writes nothing | `loggedThrough = D`; nothing is written to the database | 11.4, 11.12 |
| Logged or dismissed early never becomes outstanding | `loggedThrough` is set to the coming due instant | 11.4, 11.8 to 11.10, 11.12 |
| Given an earlier time on a day it was dismissed early, it comes due at that time; on a day it was logged early, it does not | A change of time clears `loggedThrough`, and `all(in:)` raises it again to the due instant of the link row, which only a logged occurrence has (Q58) | 11.3 |
| Deleting or editing the logged dose changes nothing | The link row goes by cascade; `loggedThrough` is on the schedule | 11.11, 13.1, 13.2 |
| Ended without a log writes nothing | Nothing is stored per occurrence | 11.4 |
| Follows the local clock through a zone change | `zone` is read at each call | Q33 |
| Due once a day when the clock changes | A time the clock skips is due as the clock passes it; one it repeats is due at the first | 11.3, Q49 |

```swift
public struct ScheduledDoseStore: Sendable {
    public func all() -> [ScheduledDose]                 // UserDefaults key `dosing.schedules`, one JSON array
    public func all(in db: Database) throws -> [ScheduledDose]  // `loggedThrough` raised to the latest due instant a link row holds
    public func add(_ s: ScheduledDose) throws           // throws at four (11.1)
    public func update(_ s: ScheduledDose) throws        // sets effectiveFrom when isOn becomes true or minuteOfDay changes
    public func delete(_ id: UUID)
    /// Writes one insulin event timed at `at` and logs the occurrence, or does nothing where it is neither outstanding nor `shown`.
    public func log(_ occurrence: Occurrence, at: Date) throws -> Bool
    /// Ends the occurrence `shown` gives by raising `loggedThrough` to its due instant; nothing else, and nothing in the database.
    public func dismiss(_ occurrence: Occurrence)
    public func confirm(_ question: ScheduleQuestion) throws    // `Yes` to 11.10
}
```

`shown` is the occurrence Home shows (11.8). Of the schedules that are on, it takes the one whose latest due instant `D` (with `D > effectiveFrom`) is the latest; where that occurrence is outstanding, it is shown. Otherwise, of the `nextDue(after: now)` occurrences of schedules that are on, no more than 2 hours after `now` and not logged, it takes the earliest, so once one is logged early the next within 2 hours shows. Of two that qualify at the same instant, the lower schedule identity; once that one is logged or dismissed, the other. An earlier occurrence that is still outstanding is never shown once a later one has come due; it ends as 11.4 says, and its reminders run as before.

`log` is one transaction: check that the occurrence is outstanding or `shown`, insert the insulin event (`HandEntry.insulin`, `EventLog.insert`) with the schedule's units and kind as they stand, the product name for the kind and the instant passed in, then the link row holding the schedule and the due instant (11.5). A throw leaves both undone (11.7). After the commit it writes `loggedThrough` to the schedule. An occurrence counts as logged when `loggedThrough` reaches its due instant or a link row holds that due instant, so an app that stopped between the two writes shows no card for a dose already logged. `all(in:)` folds the link rows in; `log`, `InsulinDoseSaver`, `HomeDosing` and `ReminderScheduler` read the schedules through it, and the settings page through `all()`. The due instant is read by nothing in `DoseCalculator`.

`ScheduleMatcher.match(dose:schedules:now:zone:) -> Match` is pure. For each schedule that is on and of the dose's kind it considers the outstanding occurrence and the next one due and not yet logged:

| Result | Condition | Criteria |
| --- | --- | --- |
| `.log(occurrence)` | `dose.time ≥ due − 60 min`; among several schedules, the due instant nearest the dose's time; of two as near, the earlier due, then the lower schedule identity | 11.9 |
| `.ask(question)` | no `.log`, and `due − 6 h ≤ dose.time < due − 60 min` for either occurrence (Q48); among several, the nearest, by the same order | 11.10 |
| `.none` | otherwise | |

`ScheduleQuestion` holds the occurrence, the dose's identity and the text `Is this your 19:30 basal?`. The alert on `RootTabs` shows it with `Yes` and `No`, once no cover or sheet is up; `Yes` calls `confirm`, which writes the link and `loggedThrough` where the dose still exists and has no link (11.11). `No` and an unanswered question write nothing; the question is held in memory only.

`HomeDosing` (`@MainActor @Observable`) follows the records and the schedules while Home shows (`observe`), works out again at each change of either and at the start of each minute, which is when a dose comes due, and publishes `card: HomeDosing.Card?`, the occurrence `shown` gives (11.8), and the lines of [Lows](#lows). The card holds the occurrence, units, kind and `hoursSinceLast`: whole hours, rounded down, since the latest dose of that kind, nil where there is none within 72 hours. `ScheduledDoseCard` draws it: its `Log 15 U basal` control is a `SaveButton` over `log(occurrence)`, which logs at the instant it is chosen; `Adjust` sets `EntryPrefill.insulin = .adjust(occurrence)` and opens the insulin sheet; the dismiss control calls `dismiss(occurrence)` (11.12); the fourth control selects the Settings tab and shows Insulin settings. For one second from a press of `Log` or `Dismiss` every control on the card is disabled, so the second tap of a double tap does nothing to the next dose, whose card can show at once (Q57). No control on the card is larger than a Home quick-entry button ([home.md](../platform/visual/pages/home.md)). `RootTabs` keeps the Settings tab's navigation path for that.

### Reminders

```swift
public enum ReminderPlan {
    public static func make(schedules: [ScheduledDose], interval: Int, repeats: Int,
                            now: Date, zone: TimeZone) -> [PlannedReminder]
}
public struct PlannedReminder: Equatable, Sendable {
    public var identifier: String        // "dose.<schedule id>.<yyyyMMdd of the due day>.<k>"
    public var fire: DateComponents      // year, month, day, hour, minute; no time zone
    public var title: String             // "15 U basal"
    public var schedule: UUID, dueDay: String
}
public protocol NotificationCentre: Sendable { /* the calls of UNUserNotificationCenter this design uses */ }
public actor ReminderScheduler {
    public init(schedules: ScheduledDoseStore, centre: any NotificationCentre)
    public func run() async              // refresh, then again after each `InsulinSettingsStore.changes()`
    public func refresh() async          // plan, then make pending and delivered match it
    public func permission() async -> PermissionState                          // asks for nothing
    public func requestPermissionIfUndetermined() async -> PermissionState     // refreshes after the answer
}
public struct ReminderResponse: Equatable, Sendable {       // read from the action and the notification's request
    public enum Action: String, Sendable { case log, adjust, open }
    public let action: Action, schedule: UUID, dueDay: String
    public static var category: UNNotificationCategory
}
public struct ReminderActions: Sendable {
    public init(schedules: ScheduledDoseStore?, reminders: ReminderScheduler?,       // nil where the database could not be opened
                adjust: @escaping @MainActor @Sendable (Occurrence?) -> Void, openHome: @escaping @MainActor @Sendable () -> Void)
    public func handle(_ response: ReminderResponse) async
}
```

Refreshes run one after another, and each reads the schedules as it starts, so the last to run has seen every change. The scheduler reads through a `ScheduledDoseStore` of its own; the app's store has the `afterChange` that calls it.

| Rule | Mechanism | Criteria |
| --- | --- | --- |
| Which occurrences | Per schedule that is on: the outstanding occurrence, and the next `days` occurrences not logged, `days = min(7, ⌊64 ÷ (schedules on × (repeats + 1))⌋)` | 12.6 |
| Which reminders | For `k` in `0…repeats`: `due + k × interval`, kept only where it is after `now` and before the schedule's next due instant | 12.1, 12.2, 11.4 |
| The system's limit | The plan is sorted by fire time and cut to the first 64. Each schedule has at most `repeats + 1` reminders in any 24 hours, so the cut never shortens the `days` of 12.6 | 12.6 |
| Trigger | `UNCalendarNotificationTrigger` on the date components, not repeating, so each fires on the device's local clock with the app not running | 11.3, 12.6 |
| Content | Title only (`15 U basal`), default sound, category `scheduledDose`, `userInfo` with the schedule and the due day. Interruption level time-sensitive, which the entitlement `com.apple.developer.usernotifications.time-sensitive` in `Config/Medata.entitlements` allows. No body, badge or subtitle | 12.1, 12.7 |
| Refresh | Pending requests not in the plan are removed and missing ones added; one that holds another title or time under the same identifier is replaced. Delivered notifications whose occurrence is not outstanding are removed | 12.3 |
| With the app open | The delegate's `willPresent` shows the reminder as at any other time | 12.1 |
| When | At every launch, foreground or background; on entering the foreground; after any change to a schedule, the interval or the repeat count; after any log | 12.3, 12.6 |
| Logged or dismissed early | Its occurrence is not in the plan, so nothing is delivered | 12.1 |

Dosing is the only user of local notifications, so the whole of the system's 64 is its own.

`MedataApp.init` registers the category and sets the notification delegate, `ReminderDelegate`, so both exist for a background launch. The delegate opens the database for each response where it is not open yet ([platform design](../platform/design.md#platform-module)). `ReminderActions.handle(_:)` resolves the occurrence from the schedule and the due day in the current zone:

| Response | Behaviour | Criteria |
| --- | --- | --- |
| `Log` (no foreground option) | `ScheduledDoseStore.log(occurrence, at: now)` in the background launch, then `refresh`. Where the occurrence is neither outstanding nor `shown`, nothing is written. On a throw nothing is refreshed, so the pending reminders stand | 12.4, 12.5, 11.5 |
| `Adjust` (foreground option) | Sets `EntryPrefill.insulin = .adjust(occurrence)` and calls `router.open(.entry(.insulin))`, deferred as [platform 6.10](../platform/requirements.md#6.10) says. Where the scheduled dose is no longer stored, the sheet opens with no prefill | 12.4, 11.6 |
| The notification itself | `router.select(.home)` | 12.4 |

Permission is requested by `requestPermissionIfUndetermined` when a scheduled dose is switched on while the state is undetermined (12.8). Insulin settings shows the platform's `PermissionNotice` beside the scheduled doses while the state is denied; schedules, the card and logging do not read the permission (12.9).

### Insulin settings

```swift
public struct InsulinSettingsStore: Sendable {
    public func read() -> InsulinSettings                 // UserDefaults key `dosing.settings`, one JSON value
    public func changes() -> AsyncStream<Void>
    public func set<V: RangedSetting>(_ setting: WritableKeyPath<InsulinSettings, V>, to value: V.RawValue) throws
    public func set<V: RangedSetting>(_ setting: WritableKeyPath<InsulinSettings, V?>, to value: V.RawValue?) throws   // nil clears
    public func clearUsualMeal()
}
```

Each setting is a small type with a failable initialiser that holds its range; `set` throws on a value outside it before any write, and the stored value stays as it was (10.4). A write touches `dosing.settings` only (10.5). Settings and schedules are in `UserDefaults`, not the database (owner's decision of 2026-12-12, `docs/agent-notes/records-design-inputs.md`), so a build that recreates the database keeps them.

| Setting | Range | Until set | Criteria |
| --- | --- | --- | --- |
| Product name, bolus and basal | 1 to 40 characters | `Fiasp`, `Lantus` | 10.2 |
| Ratio per band | 1.0 to 60.0 g/U | absent in storage; the calculation uses 10.0, 5.0 for breakfast | 2.4, 7.2 |
| Correction target | 4.0 to 10.0 mmol/L | absent; clearable | 4.3 |
| Sensitivity per band | 0.1 to 20.0 mmol/L per U | absent; clearable | 4.3 |
| Reduction per activity kind | 0 to 100 per cent | 0 | 3.1 |
| Lookback | 1 to 72 hours | 36 | 3.3 |
| Usual meal | start and end minute of day, 1 to 999 g | absent; on only with all three; clearable | 14.1 |
| Reminder interval | 5 to 240 minutes in steps of 5 | 30 | 12.2 |
| Repeat count | 0 to 12 | 4 | 12.2 |

The page (10.1) is one list in that order with the scheduled doses after the usual meal. A ratio row shows the band's name and hours, the ratio, and `= N U per 10 g` from `roundedQuotient(1000, ratio.raw)` in tenths (10.3). A number or a name is stored as its editing ends, and the row then shows what is stored; an emptied field clears the target or a sensitivity and leaves any other setting as it was. A scheduled dose row edits its time, units, kind and switch in place; a new dose is off, and `Add` is disabled at four (11.1). `InsulinSettingsModel` holds what the page shows. It reads the permission to notify as the page opens and each time the app becomes active, and requests it only as a dose is switched on (12.8, 12.9).

### Lows

```swift
public enum Lows {
    public static func find(readings: [LowReading], carbohydrate: [CarbohydrateEvent],
                            dismissals: [Date], now: Date) -> [UnansweredLow]
}
public struct UnansweredLow: Equatable, Sendable {
    public var firstReading: Int64                 // the reading's `seq`
    public var time: Date, lastReading: Date
    public var entryTime: Date           // the time the entry sheet opens with (15.3)
}
```

`HomeDosing` loads the glucose readings from 25 hours before `now`, the meals and intakes of the same period and the `noeat` rows, keeps the readings below `lowerBound` and calls `find`. `MedataKit` sets `lowerBound` from glucose's target range and after each change to it.

| Step | Rule | Criteria |
| --- | --- | --- |
| Group | Readings in time order; a gap of 60 minutes or more starts a new low. A low starting more than 24 hours before `now` is dropped, which covers any run that began before the loaded period | section 15 |
| Answered | A meal, or an intake above 0 g, timed from the low's time to 30 minutes after its last reading | 15.1 |
| Dismissed | A `noeat` time from the low's time to its last reading | 15.4 |
| Shown | The latest low whose time is 30 minutes to 24 hours before `now`, where it is unanswered and not dismissed; otherwise none. An earlier low never takes its place | 15.2 |

`entryTime` is the low's time; it is the one place that default is set. The line shows `low at 04:10 · add what you had` and a `noeat` button, and makes no sound, haptic or notification (15.5). Tapping the line sets `EntryPrefill.time = entryTime` and calls `router.open(.entry(.intake))` (15.3). `Enter amount` hands the amount form the time the preset list shows, so one the user changed there is kept. `noeat` inserts one `low_dismissal` row. The line follows the observation, so it goes when the low is answered or its readings are deleted (15.6).

## Data Models

Dosing's tables hold only what belongs to records; they are in `medata.sqlite`, created by `DosingSchema.create`, which `MedataKit` lists after Records' schema function. Its settings and schedules are in `UserDefaults` (below). Instants are integer milliseconds in UTC; identities are UUID text. Values with one decimal place are stored as integer tenths.

```sql
CREATE TABLE insulin_schedule_link (
  event_id TEXT PRIMARY KEY REFERENCES event(id) ON DELETE CASCADE,
  schedule_id TEXT NOT NULL, due INTEGER NOT NULL
);
CREATE TABLE dose_snapshot (
  event_id TEXT PRIMARY KEY REFERENCES event(id) ON DELETE CASCADE,
  reading_seq INTEGER REFERENCES reading(seq) ON DELETE CASCADE,   -- the glucose reading it used, or NULL
  rule_version INTEGER NOT NULL, reference_time INTEGER NOT NULL,
  suggested_units INTEGER NOT NULL, working TEXT NOT NULL
);
CREATE INDEX dose_snapshot_reading ON dose_snapshot(reading_seq);
CREATE TABLE dose_snapshot_name (
  snapshot_id TEXT NOT NULL REFERENCES dose_snapshot(event_id) ON DELETE CASCADE,
  event_id TEXT NOT NULL REFERENCES event(id) ON DELETE CASCADE,
  PRIMARY KEY (snapshot_id, event_id)
) WITHOUT ROWID;
CREATE INDEX dose_snapshot_name_event ON dose_snapshot_name(event_id);
CREATE TRIGGER dose_snapshot_named_deleted AFTER DELETE ON dose_snapshot_name
BEGIN DELETE FROM dose_snapshot WHERE event_id = OLD.snapshot_id; END;
CREATE TABLE low_dismissal (
  reading_seq INTEGER PRIMARY KEY REFERENCES reading(seq) ON DELETE CASCADE,
  time INTEGER NOT NULL            -- a row is a `noeat` choice (15.4)
);
```

| Table | Notes | Criteria |
| --- | --- | --- |
| `insulin_schedule_link` | The due time and schedule kept beside an insulin event. `schedule_id` is not a foreign key, so the row outlives its schedule. It goes with its insulin event. | 11.5, 13.1, 13.3 |
| `dose_snapshot` | `working` is the `DoseWorking` as JSON, written once; no code path updates the table. It holds every item of 9.2: the rule's version, the subject, the reference instant, band, ratio and its default flag, the reading, target and sensitivity, the reduction with its lookback and activities, the two sums with their items, every term, the absent inputs, the assumed items, the result and the suggested dose. | 9.1, 9.2, 9.4, 9.5, 10.5, 14.4 |
| `dose_snapshot_name` | One row per meal, intake, activity and bolus the snapshot holds the identity of: the subject, the reduction's activities, and the stored items of both sums. Deleting any of them removes the name row by cascade, and the trigger removes the snapshot whole; the insulin event the snapshot belongs to and every other record are untouched. The glucose reading is named by `dose_snapshot.reading_seq`, whose cascade removes the snapshot directly. | 13.1, 13.4 |
| `low_dismissal` | A row is one `noeat` choice; `time` is the first reading's. It goes with that reading by cascade. | 15.4 |

Deletion needs no call from Records into Dosing: the foreign keys and the trigger run inside `RecordDeletion`'s transaction, singly or in bulk ([records design](../records/design.md)). Editing an insulin event touches none of these tables (9.4, 9.5).

All four tables are `records` in `SchemaCatalogue`, and the export archive takes them ([records 12.1](../records/requirements.md#12.1)).

| `UserDefaults` key | Holds | Criteria |
| --- | --- | --- |
| `dosing.settings` | `InsulinSettings`: the two product names, the correction target, the lookback, each band's ratio and sensitivity (absent until set), each activity kind's reduction, the usual meal, the reminder interval and repeats | section 10; 2.4, 3.1, 4.3, 14.1 |
| `dosing.schedules` | The scheduled doses, each with its id, minute of day, units, kind, on or off, `effectiveFrom` and `loggedThrough`. Written with the two seeded doses (15 U basal at 07:30 and 19:30, both off) when the key is absent and never otherwise, so a deleted seed stays deleted | 11.1, 11.2 |

Dosing supplies both to the export as `ExportSetting` rows. It keeps nothing in the App Group container or the Keychain, and writes no files.

`DoseRule.version` identifies the rule of sections 1 to 5 and is written to every snapshot (9.6). Any change to what `DoseCalculator.calculate` returns for the same inputs raises it; the golden test below fails until it is raised.

## Error Handling

| Condition | Behaviour |
| --- | --- |
| A setting outside its range | `set` throws before writing; the row shows the value it had (10.4). |
| A fifth scheduled dose | `add` throws; the page's `Add` is disabled at four. |
| `InsulinDoseSaver.save` throws | The transaction is rolled back: no event, snapshot or link, and the occurrence stays outstanding. `SaveButton` keeps the sheet open with its values (11.7). |
| `log` throws from the Home card | As above; the card stays. |
| `log` throws from a notification, including `Storage.init` failing before first unlock | Nothing is written and the reminders are not refreshed, so the rest are delivered (12.5). A throw is logged in the `code=` of `event=reminder_action`. |
| The read of the schedules throws in a refresh | The notifications stay as they are; logged as `event=reminder_read_failed`. |
| A snapshot names a record deleted while the sheet was open | The dose is saved with no snapshot. |
| `Log` on a notification whose occurrence has ended | Nothing is written (11.5); the next refresh removes the notification. |
| The dose-context read throws | `working` becomes nil and no pill is drawn; `Log(category: "dosing")` records `event=dose_read_failed` with no value. |
| Adding a notification request fails | Logged as `event=reminder_add_failed` with a count; the next refresh tries again. Home's card does not depend on it. |
| The read behind Home's card and lines throws | What shows stays, and the next minute reads again; logged as `event=home_read_failed`. |
| The write of a `noeat` choice throws | The line stays; logged as `event=noeat_failed`. |

`Log` calls in Dosing carry identities, counts, durations and codes only ([platform 2.5](../platform/requirements.md#2.5)). Every line is made by `DosingLog`, and `DosingLogTests` renders each one and checks its fields. Beside the failures above, the phone checks read these, all in the category `dosing`:

| Line | Written |
| --- | --- |
| `event=dose_read ms=` | Each read behind a suggested dose, from its start to the end of the calculation |
| `event=reminders_refreshed pending= delivered_removed=` | Each refresh that read the schedules: the reminders the system now holds, and those it removed from the delivered ones |
| `event=reminder_action action=log\|adjust\|open written=0\|1` | Each response to a reminder, with whether it wrote a dose |
| `event=notification_permission_requested` | The request for permission to notify |
| `event=occurrence_logged schedule=` | Each occurrence logged, however it was |

## Risks and Assumptions

- Risk: the cascades and the trigger make `Delete All Records…` miss [records 10.12](../records/requirements.md#10.12) | Verify: Records' delete-all device check, run with 1,000 snapshots stored | If wrong: it is Records' risk to resolve ([records design](../records/design.md)); Dosing adds no clean-up of its own.
- Risk: the dose read misses 300 ms at 1,000,000 readings and 20,000 other events (6.6) | Verify: the performance test below, on the reference device | If wrong: the observation is narrowed to the insulin, meal, intake and activity types and the glucose read is refreshed on the minute tick.
- Risk: a foreign key cascade into `dose_snapshot_name` does not fire the trigger | Verify: the deletion tests below | If wrong: the trigger moves to `BEFORE DELETE ON event`.
- Assumption: the notification delegate is set before the system delivers a `Log` response at a background launch; `MedataApp.init` is early enough.

## Testing Strategy

Package tests use Swift Testing and run on macOS with `swift test`. The clock, the zone and the notification centre are parameters, so no test waits or reads the device.

| Area | Tests |
| --- | --- |
| `Tenths` | `roundedQuotient` at halves, both signs; `wholeUnits` gives 4 for `3.5` and 0 for `0.4` (1.2). |
| `Band` | Each boundary hour belongs to the band it starts; the same instant with two offsets gives two bands (2.1, 2.2). |
| `InsulinCurve` | The six values of 5.2 within 0.001; 1 at and before 0; 0 at and after 360; never rising across 0 to 360 in one-minute steps. |
| `DoseCalculator`, the worked table | The fixture above gives the seven rows of the table, term by term, and `11 U`. |
| `DoseCalculator`, cases | One per rule: absent total gives nil (1.3); each absent input alone (1.4, 4.4); a reading 30 and 31 minutes old (4.1); a negative correction against uncovered carbohydrate (5.6); the floor with its removed amount (7.5); a correction with and without activity (3.4); the greatest reduction applied once (3.2); a bolus at 0, 359 and 360 minutes (5.3); the subject left out of the uncovered sum by identity; an earlier intake with its own reduction and its own band (5.4); a basal dose changes nothing; a result above 60 U is not capped (7.8); an intake of 0 g adds nothing and gets no line (7.11). |
| `DoseCalculator`, usual meal | A bolus in the window with no food is covered; food 45 and 46 minutes away; the subject 45 and 46 minutes away; the item is marked assumed; a later intake removes it (14.2 to 14.5). |
| `DoseCalculator`, properties | Seeded random inputs through a parameterised test: the same inputs give the same working (1.5); the five terms sum to `sum` and `result = max(sum, 0)` (7.1); `suggested = wholeUnits(result)`; an intake needing `N.0` U with an `N` U bolus at the same time gives equal `remaining` and `uncovered` at every minute to 360 (Decision 2); shuffling the event arrays changes nothing. |
| Rule version | Golden files of inputs and their `DoseWorking` JSON, named by `DoseRule.version`, one value a line with sorted keys. The folder holds exactly the declared cases. A change of output fails the test with the instruction to raise the version and write new files (9.6). |
| `WorkingLines` | Each row of the working table; the verbatim strings of 7.6, 7.10 and 7.11; zero terms have no line; the result line's terms sum to its figure. |
| `DoseContextLoader`, `SuggestedDoseModel` | Against a temporary database: the windows; a write of an event or setting reaches `working`; setting `subject` reads nothing; computing writes nothing, checked by the database's change counter (1.7); `given` at 45 and 46 minutes (6.5). |
| `InsulinSheetContext` | One test per row of the opening table and per condition of 8.3; the cap at 60; a kind switch chooses again; `shouldOfferBolus` at 45 and 46 minutes and below 1 U (8.6). |
| `InsulinDoseSaver`, snapshots | A snapshot for rows 2, 3 and 4 whatever units are saved, none for basal or rows 1, 5 and 6 (9.1, 9.3); editing the dose and changing a named record leave the JSON byte-identical (9.4); deleting the dose removes the snapshot and link only (13.1); deleting a named meal, intake, reading or activity removes the snapshot and leaves the dose, its link and the other records (13.4); a forced failure leaves nothing written (11.7). |
| `ScheduleClock`, `ScheduledDoseStore` | Seed rows (11.2); one test per row of the rules table; clock-change days; a zone change; `shown` gives the latest due while outstanding, never an earlier one still outstanding, the next within 2 hours and not at 2 hours and a minute, and nothing once that one is dismissed; `dismiss` changes no table, checked by the database's change counter (11.8, 11.12). A property test drives seeded random sequences of switch, retime, log, delete-dose and clock advance and checks: at most one outstanding per schedule; a logged occurrence is never outstanding again; `log` on one neither outstanding nor `shown` writes nothing (11.4, 11.5, 13.2). |
| `ScheduleMatcher` | The 60-minute and 6-hour edges; another kind never matches; nearest of several, and the same one whatever order the schedules are in; a dose logs at most one occurrence (11.9 to 11.11). |
| `ReminderPlan`, `ReminderScheduler` | The plan never exceeds 64 and covers the days of 12.6 for every combination of 1 to 4 schedules and 0 to 12 repeats; reminders stop before the next due instant; an early-logged occurrence has none; against a fake centre, refresh removes pending and delivered reminders of an ended occurrence and leaves the rest (12.1 to 12.3); a failed `Log` leaves the pending set unchanged (12.5); content has a title and nothing else but the sound (12.1, 12.7). |
| `InsulinSettingsStore` | Each range's edges; a rejected value leaves the setting as it was (10.4); a settings write changes nothing else (10.5); clearing the target, a sensitivity and the usual meal. |
| `Lows` | Runs split at 60 minutes; answered by a meal and by an intake above 0 g, not by one of 0 g; the 30-minute and 24-hour edges; dismissal by time survives a change of bound; deleting the first reading removes the `noeat` row (15.1 to 15.6). |
| Performance | With 1,000,000 readings and 20,000 other events: the dose read and calculation; `Delete All Records…` with 1,000 snapshots. Timed on macOS as a guard; the limits are checked on the phone. |

App tests run on the simulator with a Debug stub build.

| Area | Tests |
| --- | --- |
| Dose pill (UI test) | Shown on the review, meal detail, the amount form and the correction case of the insulin sheet; absent with no total; follows a typed amount; opens the working. |
| Insulin sheet (UI test) | Opens by itself after `Record`, the amount form and a preset; does not after an edit or a backdated entry; the source line for each row; one tap saves at the opening value. |
| Home (UI test) | A card appears 2 hours before its due time with a stubbed clock and stays at its due time; with two schedules due, only the later shows; `Log` removes it, the dismiss control removes it and writes no record, a double tap on either acts on one dose where another's card follows, `Adjust` opens the sheet on the schedule's kind and units; no card control is taller or wider than a quick-entry button; the low line appears, opens the preset list at the low's time, and `noeat` removes it. |
| Insulin settings (UI test) | Every row of 10.1 is present; an out-of-range value is not kept; the denied notice shows with notifications denied. |

Checked on the phone once the app is built:

- A reminder is delivered with the app not running, and repeats at the interval.
- `Log` on a notification writes the dose without opening the app, with the phone locked after first unlock, and clears the remaining reminders.
- `Log` on a notification before the first unlock after a restart writes nothing and the reminders continue.
- `Adjust` on a notification opens the insulin sheet from a cold start.
- A reminder set in one time zone fires at the same local time after the zone changes with the app not running.
- With four schedules on and a repeat count of 12, the pending count is 64 or fewer and a day of reminders arrives.
- The permission request appears when a scheduled dose is first switched on, and not before.
- A suggested dose follows a new reading, a saved dose and a changed ratio within 300 ms with 1,000,000 readings and 20,000 other events stored (6.6).
- `Delete All Records…` with snapshots stored meets [records 10.12](../records/requirements.md#10.12).

## Not yet designed

| Criterion | What is open | What the design does until it closes |
| --- | --- | --- |
| 15.3 | Whether the low's first reading is the best default time for carbohydrate entered from the low line, against its lowest reading or some minutes before glucose turns up, is not settled from published evidence ([decision Q43](decision_log.md)). It closes when the source is recorded in [references.md](../../docs/references.md) and 15.3 cites it, changed if the evidence differs. | `UnansweredLow.entryTime` is the low's first reading, as 15.3 says, and is set in one place. |
| 12.3 | Where an occurrence ends because the next comes due while the app is not running, iOS gives no way to remove its delivered notifications until the app next runs. | They are removed at the next launch of any kind; `Log` on one writes nothing. |
| 12.8 with [platform 3.4](../platform/requirements.md#3.4) | iOS shows no purpose line on the notification permission request. | The request is made at first switch-on with the system's own wording. |
| 14.1 | A usual-meal window whose end is earlier than its start. | The window runs through midnight. |
