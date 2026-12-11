# Records design: inputs gathered so far

No `specs/records/design.md` exists yet. The design was stopped before any of it was written, so that all six specs' requirements are settled first. These are the design-relevant findings from the requirements work and its two reviews (2026-12-04), kept so the design does not have to rediscover them. Criterion numbers refer to `specs/records/requirements.md`.

## Constraints already fixed by platform

- Module `Records` depends only on `Platform` (GRDB allowed). Operations that span modules, such as deleting a meal with everything derived from it and assembling the export, live in `MedataKit`, which passes other modules' data in as values (platform design, Package modules).
- Pages owned by records: `Graph/`, `Graph/GraphOptions`, `Records/`, `Records/DeleteByDate`, `Entry/`, `Entry/Intake`. Export is a Settings row with an action and no page.
- `EntryMode` in `Navigation` has five cases (`intake, carbohydrate, insulin, glucose, activity`); the requirements have four modes, with the preset list as the opening view of carbohydrate (3.1). The design must say how the two map.
- Saving goes through the shared `SaveButton` (platform 6.14–6.16). A surface with unsaved input calls `router.setHoldsWork`.
- The schema is one function per module registered as a single GRDB migration with `eraseDatabaseOnSchemaChange`; any schema change wipes the data (platform 1.4). Adding an event type must therefore not change the schema (1.2): type is a plain text column with no `CHECK`.
- Colours: `seriesGlucose` (cgm, system red), `seriesGlucoseBgl` (lighter red), `seriesCarbs`, `seriesInsulinBolus`, `seriesInsulinBasal`, `seriesActivity`, `bandActivity`, `bandTarget`.

## Findings the design must handle

| Topic | Finding | Criteria |
| --- | --- | --- |
| Export | Copying the live database file carries deleted rows out in free pages and the write-ahead log, and may include tables that hold what developer mode collected. Build the archive's database as a fresh copy (`VACUUM INTO` or a table-by-table copy inside one read transaction), not a file copy. | 12.1, 12.4, 12.5 |
| Export | A meal must be in the archive with all its artefact files or not at all, while writes continue. Artefact files are immutable once written (platform 1.3), which makes a snapshot of the file list at the read transaction's start sufficient. | 12.5 |
| Export | Temporary archive must be removed after the share completes or is cancelled, and swept at launch. | 12.7 |
| Deletion | Event removal can be transactional; file removal cannot. Needs a durable record of pending removals that is retried at each launch and is excluded from every read, export and developer pull. | 10.9 |
| Deletion | A bulk delete acts on the identities captured when its count was shown, not on a re-run query. | 10.7 |
| Deletion | Chunk `IN` lists below SQLite's bound-variable limit; one change notification per bulk operation. | 1.5, 10.12 |
| Timeline | Runs are a view-model concern: computed from the filtered, ordered list, broken at local midnight and at any other listed record. Open state must be keyed by reading identity, not by row position, so a run stays open as readings join it and when it splits. | 9.3, 9.4 |
| Timeline | Keeping the topmost visible record in place while rows are inserted above needs explicit scroll anchoring; default `List` behaviour should be verified early. | 9.5 |
| Timeline | 1,000,000 events (one `cgm` reading a minute since 2026-12-06): the list cannot load every row. Page by time window, and compute run counts in SQL. | 9.8 |
| Entry | Right-to-left digit entry must tell an empty field from a typed zero (macros), replace a prefilled value on the first digit, and reject only keystrokes above the maximum. One shared number field (listed in `visual/components.md` shared elements). | 2.3–2.6, 3.2 |
| Entry | An edit keeps the event's time unless the user changes it; a new record with untouched time is stamped at save, not at sheet open. | 2.2, 8.2 |
| Entry | Glucose and activity events need a stored mark (`manual`) to decide editability; insulin and intake are always editable. | 6.2, 7.3, 8.1 |
| Presets | A deleted starting preset must not return, so the three are written only when the `UserDefaults` key is absent, never when the list is empty. | 4.6 |
| Graph | 45,000 readings a month drawn without decimation. Series are computed once per data or range change, not per render. Gap rule: break the line where readings are over 15 minutes apart; an isolated reading is a point. | 11.2, 11.14 |
| Graph | Periods use the device's current time zone; a clock-change day is 23 or 25 hours. Activity spans end at the event's time and are clipped to the period; include activities that overlap the period's start. | 1.6, 11.6 |
| Day and week | Monday-first week comes from the `en_IE` locale; fix the calendar explicitly so a device region does not change it. | 1.6 |

## Decisions that affect design, already in the records decision log

Q3 (a preset keeps no reference to its meal), Q8 (export contents), Q11 (date and all deletes ignore the filter), Q13 (runs do not cross midnight), Q15 (bounds assume one cgm reading a minute), Q19 (every event keeps its time zone), Decision 1 (collapsed runs).

## Decided by the owner

- Settings that other specs keep (insulin settings and scheduled doses, the target range and hold window, the `noeat` choices) live in `UserDefaults`, not in the database (owner's review comment, 2026-12-12). Each owning module supplies them to the export as `ExportSetting`s, which the export writes to `exported_setting` on the copy (records 12.1), so they still leave the phone in the archive.
- Presets live in `UserDefaults` too, not in the database, and stay editable on the phone (owner, 2026-12-12). The three starting presets of 4.6 are constants in the code, written to `UserDefaults` once, when the key is absent, so a deleted one does not return. `Save and add preset` (3.4) writes the intake in its database transaction and then the preset; 1.5 covers events only, so the two need not be one transaction. Presets reach the export as `ExportSetting`s (12.1). The records design draft states this (key `records.presets`).

## Not yet decided

- Whether the `Records` module or `MedataKit` owns the pending-removal record for 10.9.
- Dosing's answer on what an insulin edit does to the stored calculation snapshot (records 8.4 covers only the product name).
