# Records: the reasons behind the design

Why the records code is shaped as it is: the constraint or failure that each part of the [records design](../../specs/records/design.md) answers, and two decisions of the owner that other specs cite. The code itself is described in the notes on the [event log](records-event-log.md), [entry](records-entry.md), [timeline](records-timeline.md), [deletion](records-deletion.md), [Graph](records-graph.md) and [export](records-export.md). The criteria are those of the [records requirements](../../specs/records/requirements.md).

| Part | Reason | Criteria |
| --- | --- | --- |
| Event type is a plain text column | Any schema change wipes the stored data (platform 1.4), so a new event type must not be one. | 1.2 |
| Operations across modules live in `MedataKit` | `Records` depends only on `Platform`. Deleting a meal with all that belongs to it, and the export, need other modules' data, which `MedataKit` passes in as values. | 10.8, 12.1 |
| Export copies with `VACUUM INTO`, not the file | The live file carries deleted rows in its free pages and write-ahead log, and tables that hold what developer mode collected. | 12.1, 12.4, 12.5 |
| Export links a meal's files, then checks the meal is still stored | A meal must be in the archive with all its files or not at all while writes continue. Files never change once written (platform 1.3), so a link is a safe snapshot. | 12.5 |
| Files are removed after the commit, and swept at launch | Removing rows is transactional; removing files is not. | 10.9 |
| A bulk delete holds the scope its count was made from | The records deleted must be the ones counted, not those a second query would find. | 10.7 |
| A run's open state is the set of readings that were in it when it was opened | Kept by row position, a run would close or move as readings join it or as it splits. | 9.3, 9.4 |
| The timeline pages by day | At one `cgm` reading a minute a list cannot load every row. | 9.8 |
| A number field tells empty from a typed zero | Macros are optional, and absent is not zero. | 2.3 to 2.6, 3.2 |
| Untouched time is stamped at the save | The sheet can stay open for minutes before a new record is saved; an edit keeps the record's own time. | 2.2, 8.2 |
| Readings and activities keep a `manual` mark | It decides whether they can be edited; insulin and intakes always can. | 6.2, 7.3, 8.1 |
| Starting presets are written only when the key is absent | Written when the list is empty, a deleted one would return. | 4.6 |
| Graph series are built once for each data or range change | A month is up to 45,000 readings, drawn without thinning. | 11.2, 11.14 |
| Periods come from the calendar, fixed to `en_IE` | A clock-change day is 23 or 25 hours, and a week starts on Monday whatever the device's region. | 1.6 |

## Decided by the owner

- Settings (insulin settings and scheduled doses, the target range and hold window) live in `UserDefaults`, not in the database (2026-12-12). Each owning module supplies them to the export as `ExportSetting`s, which the export writes to `exported_setting` on the copy (12.1). The `noeat` answers are not settings: they are rows tied to their reading, as [dosing 15.4](../../specs/dosing/requirements.md#15.4) requires.
- Presets live in `UserDefaults` too and stay editable on the phone (2026-12-12). `Save and add preset` (3.4) writes the intake in its transaction and then the preset; 1.5 covers events only, so the two need not be one transaction.
