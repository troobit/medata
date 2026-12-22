# Dosing: logged quantities and the export

## Log lines

`Sources/Dosing/DosingLog.swift` builds each line as a `LogLine`; the writer logs it through its own `Log(category: "dosing")`, which a test replaces with one that records.

| Line | Written by | When |
| --- | --- | --- |
| `event=dose_read ms=` | `SuggestedDoseModel.take` | Each read the observation delivers. `ms` is the read inside the observation plus the calculation after it. A new `subject` recalculates with no read and logs nothing. |
| `event=reminders_refreshed pending= delivered_removed=` | `ReminderScheduler.apply` | Each refresh that got as far as the plan. `pending` is the plan less the adds that failed. A refresh whose read threw logs `reminder_refresh_failed` instead. |
| `event=reminder_action action=log\|adjust\|open written=0\|1` | `ReminderActions.handle` | Each response with one of the three actions; a dismissal logs nothing. A throw from `Log` is logged at error level with `code=<domain>.<code>` and no refresh follows. |
| `event=notification_permission_requested` | `ReminderScheduler.requestPermissionIfUndetermined` | Only when the request is made. |
| `event=occurrence_logged schedule=` | `ScheduledDoseStore.didLog` | After the commit of a link row, by every route: `log`, `confirm` and `InsulinDoseSaver.save`. |

- `ScheduledDoseStore.log` is the `EventLog`; its diagnostic log is `diagnostics`, an init parameter.
- `ReminderActions` writes through the scheduler's `Log`.
- The keys `pending`, `delivered_removed`, `action`, `written` and `schedule` come from `LogField.labelled(_:_:)` (`platform-services.md`, Log).
- `Delete All Records…` is timed by Records' `records_deleted`; dosing adds no line.

## Export

- The four tables are `records` in `SchemaCatalogue`, so `ExportArchive` copies them with no dosing code. A deleted reading takes its `low_dismissal` row and any snapshot with that `reading_seq` by cascade before the copy.
- `InsulinSettingsStore.exportSettings()` and `ScheduledDoseStore.exportSettings()` each give one `ExportSetting` whose value is the stored JSON; `MedataApp` adds both to the archive's settings closure.
- `MedataKitTests/DosingExportTests` builds an archive over `Schema.all` and reads it with `unzip` and `sqlite3`.
