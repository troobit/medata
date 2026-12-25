# Glucose: the logged quantities

Glucose arrives in the background, so the log is how its timing is checked on a phone. This note lists each line glucose writes, its fields and how to read them; the phone checks at the end of the [glucose design](../../specs/glucose/design.md#testing-strategy) use them. Package sources: `Sources/Platform/Log.swift` (`LogLine`), `Sources/LibreLinkUp/GlucoseLog.swift`; tests `Tests/LibreLinkUpTests/GlucoseLogTests.swift`.

Numbers such as 5.4 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/glucose/decision_log.md).

## How a line is built and written

- `LogLine` (Platform) is an event and `LogField`s as a value; `rendered` is the line as logged. `Log.info(_ line:)` writes one. It exists so a test outside `Platform` can render a line.
- `GlucoseLog` builds every line below. Each writer logs it with `log.info(_:)` through its own `Log(category: "glucose")`, all at `info`: none is emitted more than once a second. `GlucoseIngestor`, `AppleHealthSource`, `LibreLinkUpSource` (which hands it to its fetcher), `LibreLinkUpFetcher`, `SensorSource` and `GlucoseService` take that `Log` as an init parameter; the widget's `GlucoseTimelineBuilder` holds it as a property; `BluetoothSensorLink` makes its own.
- `Log` takes an optional observer, handed each line and its level as it is logged; the system log gets the line all the same. Tests give a component the `log` of a `LogLines` recorder (`Tests/GlucoseTests/TestSupport.swift`, and a copy in `Tests/LibreLinkUpTests/Support.swift`, since test targets share no code).
- `GlucoseLog` is in the `LibreLinkUp` module because that is the one module with `Platform` that both the app and the widget extension link; `WidgetShared` may not depend on `Platform`. It is not about LibreLinkUp alone.
- These lines name no count. Counts in one line are told apart by position, in the order below.
- Other glucose lines (failures, `sensor_ended`, `refresh_not_scheduled`) are written where they happen through each type's own `Log(category: "glucose")`.

## The lines

Read them from a simulator with `xcrun simctl spawn booted log stream --level info --predicate 'subsystem == "rtob.MeData" && category == "glucose"'`, and from the phone in Console with Action > Include Info Messages on.

| Line | Written by | Fields |
| --- | --- | --- |
| `ingest` | `GlucoseIngestor.ingest`, after the commit | `code` source; `count` stored, refused, newly disputed; `ms` of the transaction |
| `health_read` | `AppleHealthSource`, after a read is stored | `code` `observer`, `app_open` or `protected_data`; `count` samples read, readings stored |
| `gate_claim` | `LibreLinkUpFetcher.fetch` | `flag` granted; `code` `app` or `widget` |
| `libre_fetch` | `LibreLinkUpFetcher.fetch`, once for each request sent | `code` caller; `code` `foreground`, `app_open`, `background_task` or `widget`; `code` `ok` or the `LibreLinkUpError` |
| `widget_drain` | `LibreLinkUpSource`, after the widget-fetched points are stored | `count` points delivered: those timed after the delivered-through time |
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
- `GlucoseLogTests` check each rendered line, and that every field of every line is a number, a flag or a code of letters and underscores.
- Emission tests record what each component writes, check the lines at their points, and run `LogLines.expectFieldsOnly()`, which allows only `count`, `ms`, `flag` and `code` fields (a `code` may hold digits and dots, as error codes do): `ingest`, `health_read`, `gate_claim`, `libre_fetch`, `widget_drain`, `sensor_connected`, `sensor_disconnected`, `sensor_delivery` and `snapshot_written`. `widget_timeline` (app test target) and `sensor_restored` (iOS-only) have none.
