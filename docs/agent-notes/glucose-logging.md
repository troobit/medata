# Glucose: the logged quantities

How `specs/glucose/tasks.md` task 19 is built. Package sources: `Sources/Platform/Log.swift` (`LogLine`), `Sources/LibreLinkUp/GlucoseLog.swift`; tests `Tests/LibreLinkUpTests/GlucoseLogTests.swift`. The lines are what the phone checks at the end of the glucose design's Testing Strategy read.

## How a line is built and written

- `LogLine` (Platform) is an event and `LogField`s as a value; `rendered` is the line as logged. `Log.info(_ line:)` writes one. It exists so a test outside `Platform` can render a line.
- `GlucoseLog` builds every line below and writes them with `GlucoseLog.write(_:)`, under category `glucose`, all at `info`: none is emitted more than once a second.
- `GlucoseLog` is in the `LibreLinkUp` module because that is the one module with `Platform` that both the app and the widget extension link; `WidgetShared` may not depend on `Platform`. It is not about LibreLinkUp alone.
- `LogField` has no labelled count. Counts in one line are told apart by position, in the order below.
- Other glucose lines (failures, `sensor_ended`, `refresh_not_scheduled`) are written where they happen through each type's own `Log(category: "glucose")`.

## The lines

Read them with `log stream --predicate 'subsystem == "rtob.MeData" && category == "glucose"'`, or in Console.

| Line | Written by | Fields |
| --- | --- | --- |
| `ingest` | `GlucoseIngestor.ingest`, after the commit | `code` source; `count` stored, refused, newly disputed; `ms` of the transaction |
| `health_read` | `AppleHealthSource`, after a read is stored | `code` `observer`, `app_open` or `protected_data`; `count` samples read, readings stored |
| `gate_claim` | `LibreLinkUpFetcher.fetch` | `flag` granted; `code` `app` or `widget` |
| `libre_fetch` | `LibreLinkUpFetcher.fetch`, once for each request sent | `code` caller; `code` `foreground`, `app_open`, `background_task` or `widget`; `code` `ok` or the `LibreLinkUpError` |
| `widget_drain` | `LibreLinkUpSource`, after the widget-fetched points are stored | `count` points read from the file |
| `sensor_connected`, `sensor_disconnected` | `SensorSource`, on the link's event | none |
| `sensor_restored` | `BluetoothSensorLink`, in `willRestoreState` | `count` peripherals handed back |
| `sensor_delivery` | `SensorSource`, after a batch is stored | `count` points; `ms` from the latest reading's own time to the commit |
| `snapshot_written` | `GlucoseService`, after the write and the reload request | `count` points in the snapshot; `ms` of both |
| `widget_timeline` | `GlucoseTimelineBuilder.timeline` | `count` entries; `flag` chart widget |

## Not obvious

- No session stored means no claim and no `gate_claim` line. A refused claim has a `gate_claim` with `flag=false` and no `libre_fetch`. So the number of `libre_fetch` lines is the number of requests sent, and two `gate_claim` lines at one moment with one `flag=true` is the app and a widget claiming together (5.4).
- The trigger is `app_open` for every cycle `LibreLinkUpSource.start()` runs itself, which includes the first cycle after connecting or selecting; the schedule's later cycles are `foreground`.
- `health_read` is written only for a read that was stored. A read refused while locked writes nothing, and a failed one writes `health_read_failed`. `start()` is `app_open` at launch too, a background launch included; the observer's own first update follows as `observer`.
- `sensor_delivery`'s `ms` is negative for a reading timed ahead of the phone's clock. For a batch of held readings it is the latest one's.
- A deletion reaching the snapshot (7.5) shows as a `snapshot_written` whose count is lower than the one before.
- `widget_timeline` is not written for a placeholder or a gallery snapshot, which build no timeline.
- `sensor_restored` is iOS-only code that `swift test` never compiles; `make debug` does.
- The tests check each rendered line, and that every field of every line is a number, a flag or a code of letters and underscores. They do not read the system log, so nothing tests that a line is written at its point.
