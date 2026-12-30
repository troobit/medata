# Decision Log: Records

## Quick Decisions

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| Q1 | 2026-12-04 | Every hand-entered record (intake, insulin, glucose, activity) can be opened from Records and changed | One rule for every row the user typed; a typing mistake should not cost a delete and re-entry |
| Q2 | 2026-12-04 | Workouts are not imported from Apple Health or a watch; activity is entered by hand. An activity keeps its `manual` mark, so an imported kind can be added later as a new mark | The developer wears no watch, so an import could not be tested |
| Q3 | 2026-12-04 | A preset made from a meal keeps no reference to the meal | The preset is the user's own object; with no link there is nothing to remove when the meal is deleted |
| Q4 | 2026-12-04 | An activity kind carries no aerobic or anaerobic character | Nothing in the app reads it |
| Q5 | 2026-12-04 | An entry's time cannot be later than now | A record is of something that happened |
| Q6 | 2026-12-04 | The Intake sheet lists presets and `Enter amount` only, with no list of recent entries | A recent entry is edited from Records |
| Q7 | 2026-12-04 | The Graph has no disabled `Protein · Fat` control | A placeholder for an unbuilt series is not a requirement |
| Q8 | 2026-12-04 | The export holds the whole database and the meal artefacts, and leaves out what developer mode collected | Whatever a spec keeps in the database is the user's and leaves with the rest; developer collections leave by the wired pull |
| Q9 | 2026-12-04 | A week is Monday to Sunday and a month is the calendar month | Fixed periods make previous, next and `Now` mean one thing; Monday is the first day in `en_IE` |
| Q10 | 2026-12-04 | An activity's time is when it ended | An activity is logged after it is done, so the default time of now is right without a touch |
| Q11 | 2026-12-04 | `Delete by Date…` and `Delete All Records…` act on every type, whatever the filter | A confirmation carries only a count, so it cannot say which types it covers |
| Q12 | 2026-12-04 | A swipe reveals `Delete` and never deletes by itself | Deletion is final, so the one tap is the confirmation |
| Q13 | 2026-12-04 | A collapsed run of `cgm` readings does not cross midnight | A run is then at most a day's readings, however the filter is set |
| Q14 | 2026-12-04 | The export has no cancel control, and its database carries no trace of deleted records | A build is short; a deleted record must not leave the phone in an archive |
| Q15 | 2026-12-06 | Size bounds assume one `cgm` reading a minute, about 525,000 a year | The glucose spec stores every reading the sensor gives |
| Q16 | 2026-12-04 | A preset's name may be emoji alone | A one-glyph label is the quickest to make and to find |
| Q17 | 2026-12-04 | The `🥣 Weetbix` preset is 37 g: 2.5 Australian Weet-Bix (about 25 g carbohydrate) with one cup of milk (about 12 g) | The developer's usual serving |
| Q18 | 2026-12-06 | The Graph plots every glucose reading at its own value in the Week and Month ranges too; no averaging, smoothing or thinning | The variance is what the user reads the longer ranges for |
| Q19 | 2026-12-06 | Every event keeps the time zone it was written in (name and offset); it is stored and exported, never shown | Travel shifts meals, sleep and basal timing against the body's clock. With UTC alone a later analysis cannot tell a dose at local 07:30 from one taken mid-afternoon body time |
| Q20 | 2026-12-07 | Alcohol is an optional field on a carbohydrate entry and on a preset, in standard drinks (10 g of alcohol each) to one decimal; carbohydrate may be 0 g when alcohol is entered, as it may with protein or fat ([3.2](requirements.md#3.2)). It is not its own record type. The seeded `A pint` holds 2.2 | A pint has both, and one tap on a preset records both at one time. Alcohol changes how glucose and a long-acting dose behave overnight, so it is recorded from the start; a separate type would need two entries per drink and more screens. Standard drinks are what the label on the drink gives |
| Q21 | 2026-12-18 | The Records timeline is a `UICollectionView` list in a representable, not a SwiftUI `List` | In the scroll-position test a record inserted above a scrolled `List` moved the top row down by one row height; the collection view sets its content offset back in the same update |
| Q22 | 2026-12-20 | The type for the filter classes of 9.2 is `RecordStream` | `Stream` is also Foundation's type, so every module that imports both would have to write `Records.Stream`; glucose, dosing and estimation will all name it |
| Q23 | 2026-12-27 | On the Graph each dose shades its own insulin on board, overlapping and not added up. A basal dose falls evenly over 24 hours | User decision for the shading. Dosing has a curve for a bolus only, as basal is outside its arithmetic; an even fall is the simplest shape for insulin glargine, which is released steadily for about a day |
| Q24 | 2026-12-30 | The Graph has ranges of 3, 6 and 12 hours, and the period's title is the menu that chooses among all six | User decision: hours as in the Libre app, under a menu, with as little on the page as can be. The title already says which period shows, so nothing is added and the segmented control's row goes to the chart. A six-part segmented control is crowded and sets its words small; the options sheet would put the choice three taps away |
| Q25 | 2026-12-31 | An intake MAY hold 0 g of carbohydrate where it holds protein, fat or alcohol | User direction: fat and protein are part of what was eaten and are kept for the dose rule to use later. Cheese, looked up or typed, is an intake |

## Decision 1: `cgm` readings collapse into runs in the Records timeline

**Date**: 2026-12-04
**Status**: accepted

### Context

A sensor delivers a reading every minute, up to 1,440 a day. Listed one per row, they bury every meal, dose and activity in the timeline.

### Decision

Consecutive `cgm` readings with no other listed record between them show as one collapsed row with their count and time span; tapping it lists them in place. A filter menu switches each record type on or off.

### Rationale

The readings stay in the timeline, in their place between the records around them, and remain reachable for inspection and deletion. The filter covers the case of wanting only one kind of record.

### Alternatives Considered

- **Hide `cgm` unless the filter shows it**: simplest to build - Rejected because the timeline then stops showing everything recorded unless the user changes a setting.
- **One collapsed row per day**: Rejected because it removes the readings from their position among the day's other records.

### Consequences

**Positive:**

- The timeline stays readable at sensor cadence.
- Every reading is still individually reachable.

**Negative:**

- Run boundaries depend on the filter and change as records arrive, which the list must handle without moving the user's position.

---
