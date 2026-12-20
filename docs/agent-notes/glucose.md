# Glucose: rules, ingestion, snapshot, service, sources and surfaces

How `specs/glucose/tasks.md` tasks 1–19 are built, and what is not obvious from the code. Package sources: `Sources/WidgetShared/` (`GlucosePoint`, `GlucoseRules`, `GlucoseDisplay`, `GlucoseSnapshot`), `Sources/Glucose/` (`GlucoseSchema`, `GlucoseSource`, `GlucoseIngestor`, `GlucoseSettings`, `GlucoseService`, `SensorState`, `SensorSource`, `SensorLink`, `SensorDecoder`, `AppleHealthSource`, `HealthStore`, `LibreLinkUpSource`, `GlucoseSources`), `Sources/LibreLinkUp/` (`LibreLinkUpClient`, `LibreLinkUpSession`, `RequestGate`, `LibreLinkUpFetcher`, `WidgetFetchedStore`). Tests in `Tests/WidgetSharedTests/`, `Tests/LibreLinkUpTests/` and `Tests/GlucoseTests/`; `Tests/GateClaimer/` is a helper executable. App: `Pages/Home/`, `Pages/Settings/Glucose/`, `Shared/Components/GlucoseValueText.swift`, `App/DebugSources.swift`. Widgets: `MedataWidgets/Glucose*.swift`, `RefreshGlucoseIntent.swift`.

## Modules and wiring

- `LibreLinkUp` depends on `Platform` and `WidgetShared`; `Glucose` on `Platform`, `Records`, `WidgetShared`, `LibreLinkUp` and GRDB. `MedataKit` depends on both and lists `GlucoseSchema.create` in `Schema.all`. `GlucoseTests` also depends on `MedataKit`, for `SchemaCatalogue` and `RecordDeletion`.
- `MedataWidgets` links `Launchers`, `WidgetShared`, `LibreLinkUp`, `Platform` and `Tokens` (pbxproj IDs `…0304`–`…0307` and `…0603`–`…0606`).
- `MedataTests` also compiles the `MedataWidgets` folder, minus `MedataWidgetsBundle.swift` (exception set `…0412`), so the widget types are the test module's own.
- The lint rule for network use already allowed only `LibreLinkUp` and `RemoteEstimation`; the fixture `lint-fixtures/Packages/MedataKit/Sources/Glucose/NetworkUse.swift` shows `Glucose` is held to it.
- `MedataApp.init` creates `GlucoseService` after the export, with `WidgetCenter.shared.reloadAllTimelines`, then `GlucoseSources` over one `GlucoseIngestor` and the three sources (`HealthKitStore`, `BackgroundRefreshScheduler`, `CentralSensorLink` with `UnreadableSensorDecoder`). With no `Storage`, neither exists and no source starts. Without the App Group container it logs `app_group_unavailable` and writes the snapshot beside the database, where no widget reads it. `RootTabs` takes the service and passes `settings.target` to `GraphPage`, which hands a new range to `GraphModel.target`; the model rebuilds on a change.

## Rules (`GlucoseRules`)

- Every time comparison is in whole milliseconds, by the same floor-plus-a-microsecond conversion `Records` uses (`GlucoseRules.milliseconds`, a copy because `WidgetShared` imports Foundation only). Comparing `Date`s instead puts a reading exactly on a window edge on either side depending on how its `Date` was made.
- `minute` floors, so a time before 1970 gets the right minute.
- `current`: of two readings at one time, the later in the array wins. Callers pass readings ordered by `(time, seq)`.
- `trend`: a slope equal to a threshold must land in the state above it (8.6). The least-squares fit can leave such a slope a few units in the last place below, so the magnitude gets 1e-9 before the comparison; `aSlopeEqualToAThresholdTakesTheStateAbove` fails without it.
- `currentGlucose` is `current` and `trend` at one instant; the service, the timeline plan and the dose all use it.

## Display and timeline

- `GlucoseDisplay` formats the value with the `en_IE` locale, as `Records`' `EventText` does, so the value reads the same everywhere. It carries the reading time, not an age.
- `TimelinePlan.entries` evaluates at `now`, then at each following whole wall-clock minute for 31 minutes (so a hold window or trend ends at most a minute late), emitting an entry where the display differs from the last one emitted. With `chart`, every 5 minutes for 3 hours is always an entry. `TimelinePlan.Settings` is the hold window and target as the snapshot carries them.
- The trend symbol names are checked against the system catalogue on macOS in `everyTrendSymbolIsInTheSystemCatalogue` (AppKit `NSImage(systemSymbolName:)`).

## Ingestion

- One write transaction per delivery. Validation (finite, above 0, finite time) runs before the transaction, so an unrecognised delivery opens none.
- Readings are inserted one draft per `EventLog.insert` call so that a later reading of the same delivery finds an earlier one by `EventLog.readings(kind: "cgm", …)` over ±2 minutes.
- Values compare in whole tenths: 5.4 − 5.1 is 0.30000000000000071 in binary.
- An Apple Health `bgl` reading's row in `glucose_reading` holds its sample identifier; a disputed mark is an upsert on `reading_seq`. Writers are upserted by bundle identifier and keep the provenance the user set; only the name follows the source.
- A LibreLinkUp or sensor delivery with no reading changes neither the delivered-through time nor the exemption (decision Q23).
- `Date(milliseconds:)` and `Date.milliseconds` in `Records` are public so `Glucose` stores and reads `cgm_delivered_through` by the same conversion as `reading.time`.

## Snapshot

- `snapshot.json` is JSON with the encoder's default dates (seconds from the reference date, exact for a `Double`). `SharedContainer.write` replaces the file atomically (a new inode each write; `aWriteReplacesTheFileWhole` checks it) with `completeUntilFirstUserAuthentication` on iOS.
- `merged(with:)` is the ingestor's rule for a non-exempt LibreLinkUp delivery; `GlucoseSnapshotIngestTests` checks the two agree on seeded inputs. The `research` branch's `GlucoseSnapshotMergeTests` were for a merge of whole current values with holds; their cases are restated in `GlucoseSnapshotTests` as points merged and read through the rules.

## Settings and service

- `GlucoseSettings` clamps in property observers and in its initialiser; `load` clamps again, since a decoded value bypasses both. Stored as JSON under `glucose.settings`. The `cgm` connection is `libreLinkUp` until the user chooses (decision Q22). The export gets three rows: `glucose.holdWindowMinutes`, `glucose.targetLower`, `glucose.targetUpper`.
- `GlucoseService` starts its `ValueObservation` with `.immediate`, so `recent` is filled and the snapshot written before `init` returns. `removeDuplicates` keeps a write that changes nothing observed (an Apple Health anchor) from republishing.
- The observed value's 3-hour window is measured from the clock at each fetch, not kept moving between writes.
- `current(at:in:)` runs off the main actor and reads the hold window from a `Mutex` the `settings` setter updates.
- A failed snapshot write is logged (`snapshot_write_failed`) and asks for no reload.
- Tests wait for the observation by polling the reload counter (`waitForReloads`), then sleep briefly to show no second reload came.

## Sources: shared types

- `SourceFailure` and `SensorReadFailure` have `String` raw values, so `SourceStatus` (and the `SourceState` and `SensorState` inside it) is `Codable` by synthesis. `SourceDefaults` stores it as JSON under `glucose.source.<id>.status` and the connected flag under `glucose.source.<id>.connected`; a status that no longer decodes reads as nil.
- The copy for each `SourceFailure` is one `switch` in the app, `Medata/Pages/Settings/Glucose/SourceFailureLine.swift`; the lines are also listed under task 7 in `tasks.md`.
- `CredentialStore` (in `Platform`, next to `Credentials`) is the seam a source takes for credentials. `Credentials` conforms; tests use an in-memory store, because a `swift test` binary has no Keychain access group. `CredentialKey.sensorPairing` is stored under the account `glucose.sensorPairing`.

## Sensor

- `SensorState.derive(conditions, cgmConnection:, at:)` is the design's order table. `SensorConditions` holds everything but the `cgm` connection and the instant. Bluetooth authorisation and power are one `BluetoothState?` (nil until the central first reports), so rows 4 and 5 never hold together; the adjacent-pair test leaves that pair out. The 3-minute `Connected` window compares whole milliseconds.
- Row 7 ("the latest session threw and no reading has been read since") is kept by the source: `conditions.failure` is set when a session throws and cleared by the next batch ingested.
- `SensorSource` is an actor. Glucose settings must derive the state again as time passes (task 17), so it needs `conditions`, not only the derived state in `statuses`. `statuses` buffers the newest status only; the source yields its starting status in `init`.
- Selection: `start()` marks the sensor selected and `stop()` clears it; the source maps that to the `cgmConnection` it derives with. `disconnect()` leaves selection alone, so pairing again while the sensor is still the selected connection reconnects. `confirm(_:)` connects only while selected (5.8: the one not selected reads nothing).
- Keys: `glucose.sensor.peripheral` (identifier string) and `glucose.sensor.ended` (Bool, cleared by `confirm` and `disconnect`). `lastReadingAt` is restored from the stored status, so `since:` survives a relaunch.
- Connection loop: one `link.connect(id)` stream per connection; on `.disconnected` the loop breaks and calls `connect` again. Each `.connected` starts the session in its own task, cancelled when the connection ends, so a session that never finishes cannot hold up the reconnect. `.ended` cancels the connection task, which ends the loop.
- A session is given the stored `SensorPairing`, or one with empty content when none is stored; `confirm` deletes the stored one. Nothing writes a pairing yet: its content is the decoder's to define. A `Credentials.get` that throws skips that session (logged as `sensor_pairing_unreadable`).
- An ingest that throws `unrecognised` gives `cannotRead(.unrecognised)`; any other ingest throw is left to the ingestor's log, and `lastReadingAt` does not move.
- The app is built with `UnreadableSensorDecoder` until `Libre3Decoder` exists.

## Sensor link (`CentralSensorLink`, iOS only)

- All state is confined to one serial queue, which is also the central's delegate queue; the class is `@unchecked Sendable` for that reason. Public calls hop onto the queue; delegate callbacks are already on it.
- The central is created on first `search()` or `connect`, with restore identifier `rtob.MeData.glucose.sensor`. Restored peripherals go into `peripherals`; a later `connect` for that identifier uses the restored peripheral, and if it is already connected goes straight to discovery.
- `connect` is issued only when the central is powered on; if Bluetooth goes off under an open connection the link yields `.disconnected`, and the source's next `connect` waits for power.
- `.connected(channel)` is yielded after every service and characteristic has been discovered, so the channel looks characteristics up by `CBUUID.uuidString` (short form for 16-bit UUIDs). A discovery error still opens the channel with what was found; the decoder then fails on what it cannot reach.
- The name match is `announcesLibre`: an advertised local name (or the peripheral name) starting `ABBOTT`, from the `research` branch's Libre 3 notes. Each search publishes a peripheral once.
- Nothing in the package tests the CoreBluetooth conformer; it is compiled by `make debug` only.

## Apple Health

- `HealthKitStore` (in `HealthStore.swift`, iOS only) is the one file importing HealthKit. The anchor is an `HKQueryAnchor` archived with `NSKeyedArchiver`; the value is read in mmol/L through `HKUnitMolarMassBloodGlucose`.
- `AppleHealthSource` is an actor. Reads are chained (`lastRead`), so each starts from the anchor the one before stored. A `generation` counter, moved on by connect and disconnect, makes a read begun before either store nothing.
- `protectedDataDidBecomeAvailable` is named by its string so the file builds on macOS; tests post it on their own `NotificationCenter`.
- The ingestor's `healthAnchor()`, `clearHealthAnchor()` and `healthWriters()` are the source's reads of `glucose_state` and `glucose_health_writer`.

## LibreLinkUp client

- `product` `llu.ios`, `version` `4.16.0`, first host `https://api-eu.libreview.io`. A redirect's `region` is followed only if it is a short lowercase name, so a response cannot send the client to another domain.
- What HTTP 401 means depends on the request: `signInRejected` for sign-in, `unrecognised` for `connections`, `forcedSignIn` for `graph`. Cloudflare's 1015 page is recognised by its body whatever the status. Status 920 is read from the body.
- `LibreLinkUpSession` is `{auth, patientID}` as one JSON string under `libreLinkUpSession`; a stored string that does not decode is `credentialsUnavailable`.

## Request gate

- `gate.json` holds `lastRequestAt`, `interval` and the forced sign-in times of the last hour. Every change (claim, record, reset) is read, change, atomic write under `flock(LOCK_EX)` on `gate.lock`; `nextOpening` reads without the lock, which the atomic replace allows. Closing the descriptor releases the lock.
- No file is a fresh state; a file that does not decode is also treated as fresh (it is replaced atomically, so only a format change can cause it). A file that exists and cannot be read, or a lock that cannot be opened, refuses the claim. `nextOpening` then answers `now + 300`, so a caller waiting on it does not spin.
- `reset` (connect and disconnect) clears slow mode and the forced sign-ins but keeps `lastRequestAt`, so a reconnect followed at once by a fetch still respects 5.4.
- A `lastRequestAt` in the future refuses until it plus the interval; `reset` does not clear it, so a clock set far ahead and then corrected stops fetching until that time.
- `twoProcessesClaimingAtOnceGetOneGrant` runs `GateClaimer` twice per round; with the `flock` removed it fails in most rounds.

## Fetcher and the widget-fetched file

- `LibreLinkUpFetcher.fetch` returns `.refused`, `.signedOut` or `.fetched(points)`. It claims before reading the session, as the task orders, so `.signedOut` spends a slot.
- `WidgetFetchedStore.write(_:deliveredThrough:)` merges with the points already held, keeps only points after the delivered-through time, one a minute (first written wins), oldest first. The app never clears the file after storing its points: the widget's next write drops them. The app deletes it only on disconnect.

## LibreLinkUp source

- `start()` selects the source, drains the widget-fetched file and fetches (the gate decides), then keeps one foreground task: sleep until `max(gate.nextOpening, now + 60 s)`, refresh, repeat. The 60 s floor stops a spin if the gate reads open but its lock cannot be taken. `now` and `sleep` are injected; tests use `ManualTime`, whose sleeps end only when the test allows them.
- The drain delivers only points after the ingestor's `deliveredThrough()`. Delivering already-stored points again would spend the exemption of 7.2 (set when the user switches the `cgm` connection) on a delivery that stores nothing, and the next fetch's history would then be cut at the delivered-through time.
- After each turn the background request is resubmitted for the gate's next opening. `MedataApp.init` registers `BackgroundRefreshScheduler`; its task runs `GlucoseSources.refreshInBackground()` and is completed with `success: false` if it expired.
- `start()` publishes before it fetches. Otherwise the status reads `notSelected` (from `init`) until the fetch returns, up to the 15 s timeout.
- A 401 on `graph`: the fetcher records the forced sign-in; the source signs in again with the stored email and password, keeps the stored patient identifier, and fetches at the next opening. A rejected sign-in, or no session stored while connected, deletes the session and shows `signInRejected`; `start()` then does nothing until `connect` succeeds. The rejected state survives a relaunch because the session is gone (the next fetch is `.signedOut`).
- `generation` moves on at connect, stop, disconnect and rejection; a fetch or sign-in that finishes after one of them stores nothing. A failure from a cancelled task (stop, or the background time ending) is not shown as the state.
- `connect` stores the email, password and session only after sign-in and `connections` both succeed; if a write fails it deletes all three and throws `credentialsUnavailable`. It throws `SourceFailure` for the sign-in sheet; the source's own state stays `notConnected`.
- Status: not connected; else not selected (before `start`, or after `stop`); else the failure; else working. `lastSuccessAt` moves only when a fetch's points are stored.

## Selection (`GlucoseSources`)

- Holds the three concrete sources, as the design's interface says; Glucose settings calls `connect`, `startPairing` and `confirm` on them. `GlucoseSourcesTests` therefore runs the real sources over the fakes of their own tests (`FakeHealthStore`, `StubLibreLinkUp` behind `HeldTransport`, `FakeLink`, `FakeDecoder`), not fake `GlucoseSource` conformers: "not selected", "keeps its credentials" and "not connected at first use" are behaviour of the real sources.
- Each source's `start()` already does what an app open asks (Apple Health: anchored read when connected; LibreLinkUp: drain, then fetch if the gate grants; sensor: connect if no connection task). So launch and `sceneBecameActive` are the same call: start Apple Health and the selected one of LibreLinkUp and the sensor, in a discarding task group, so one waiting on the network delays no other (3.5). The one not selected is never started.
- `start()` on LibreLinkUp or the sensor is also what marks it selected, so the selected one is started even when it is not set up; connecting or pairing it later then reads at once. Apple Health's `start()` does nothing until connected, so it is always called.
- `cgmConnection` is `service.settings.cgmConnection`, not a copy: `select` writes through `GlucoseService.settings`, which saves it and republishes the snapshot's `libreLinkUpSelected`. Writing `UserDefaults` directly would leave the service's copy stale, and its next settings save would write the old choice back.
- `select`: store the choice, `await` the other's `stop()`, then exempt and start the selected one. The exemption comes after the stop, so a fetch finishing in between cannot spend it. After the `await`, a later `select` may have changed the choice; the earlier call then returns and the later one does the starting.
- The launch's start is kept in `launching`. `refreshInBackground()` waits for it before calling `libreLinkUp.start()`. Without the wait, on a launch for the background task, the task's own `start()` is refused by the gate (the launch's fetch has the slot), returns, and the task completes while that fetch is still running.
- `status` fills from each source's `statuses` stream in its own main-actor task, so it is empty for a moment after `init`.
- At a cold launch in the foreground the sources are started twice: by `init` and by the scene becoming active. Both are harmless: Apple Health's reads are chained, LibreLinkUp's second claim is refused, and the sensor's connection task already exists.
- `CentralSensorLink.createCentral()` creates the central synchronously (`queue.sync`) and is called from `MedataApp.init` only when `SensorSource.isPaired(in:)` and the sensor is the `cgm` connection: creating it asks for Bluetooth access.

## Home and the glucose value element

- `GlucoseValueText(text, status:)` takes the text and the status, not a `GlucoseDisplay`, because Records rows keep their own text (`6.2 mmol/L`). Records' `TimelineRowView` reads `glucose.settings.target` in its body, so a target change recolours rows through Observation.
- Home's header is `TimelineView(.everyMinute)` calling `HomePage.display(glucose, at: max(context.date, .now))`. The tick's date is the start of the minute, so a reading stored since then would otherwise be "in the future".
- `GlucoseDisplay.trendName` is the VoiceOver label of the arrow; it is never drawn.
- Debug seeds `home` (21 `cgm` readings a minute apart ending a minute ago, rising) and `disputed` (three LibreLinkUp readings today, two marked disputed).

## Glucose settings

- `GlucoseSettingsPage` reads `GlucoseSources.status` and `GlucoseService`. The sensor section derives `SensorState` in a `TimelineView(.periodic(from: .now, by: 10))` from `GlucoseSources.sensorConditions`, which `follow` refreshes on every status the sensor sends; deriving from the status alone would miss `Connected` becoming `No signal`, which no event marks.
- One action per source: LibreLinkUp shows `Disconnect` whenever connected, including after a rejected sign-in; the sensor shows `Pair` or `Disconnect`.
- Apple Health writers come from `AppleHealthSource.writers()`, reloaded by `.task(id: sources.status[.appleHealth])`; `setProvenance(_:forWriter:)` changes the writer's row and the later samples only.
- All copy is in `SourceFailureLine.swift` and the page files, and is listed under tasks 7 and 17 in `tasks.md`.
- UI tests: a `LabeledContent` row exposes its label, its value and both together as separate texts, so a copy allow-list needs all three. The "Save Password?" prompt can come late; the test's `scrollTo` dismisses it before scrolling.

## Debug fake sources

- `MEDATA_FAKE_SOURCES` (Debug only) builds the three sources over the fakes in `App/DebugSources.swift`, with credentials in memory and the shared container under the data directory, so UI tests touch no Keychain, widget file or network. What each fake does is in the comment of `GlucoseSettingsTests`. All fake types are `nonisolated`: the app target's default isolation is `MainActor`.

## Widgets

- `GlucoseWidget` (circular, rectangular, small) and `GlucoseChartWidget` (rectangular with the chart): a widget offers each family once, so the chart is a second widget.
- `GlucoseTimelineBuilder.build(now:chart:)` holds the work; `GlucoseTimelineProvider` only adapts it, and tests call the builder over a temporary directory, `RecordingCredentials` and `StubTransport`.
- While LibreLinkUp is selected the build merges the whole widget-fetched file, not only the latest fetch, so readings fetched at an earlier build stay shown when the gate refuses (11.5). Fetched points that fail to be written are not shown: the app could not store them and Home would differ. While LibreLinkUp is not selected the file is ignored, as the app drains it only while fetching.
- `GlucoseWidgetView` reads `widgetFamily` and `widgetRenderingMode` and sets `.buttonStyle(.plain)`; `GlucoseLayoutView` takes them as values and sets no button style, so a test can draw every button as a marker square and count them. Fonts per layout are on `GlucoseLayout`, so tests draw reference text in the same font.
- The text checks compare ink (the sum of alpha), which does not depend on where a drawing sits: a layout with no reading draws the ink of `—` (plus the launch row in small), and with a reading the ink of value, age and provenance. A stray word or a missing button fails them.
- `RefreshFallback` holds one constant per family, all false until the phone check shows a family cannot carry `Button(intent:)`.
- The chart is one line through the points, scaled to their lowest and highest; unlike the Graph it has no gap rule.
- `WidgetRenderingMode` is not `Sendable`, so it cannot be a Swift Testing argument; tests loop over the modes.

## Log lines (task 19)

All under category `glucose`, all `info` (none is emitted more than once a second), all from `LogField`'s `count`, `ms`, `flag` and `code` only.

| Line | Where | What the phone checks read from it |
| --- | --- | --- |
| `ingest code=<source> ms=`, then `ingest_stored`, `ingest_refused`, `ingest_disputed` each `code=<source> count=` | `GlucoseIngestor.ingest`, after the commit | Apple Health samples stored after unlock and on a background wake |
| `health_read code=<trigger> count=<samples>` | `AppleHealthSource.readOnce`, once the query returns | as above; a locked read logs `health_locked` instead |
| `gate_claim code=app\|widget flag=<granted>` | `LibreLinkUpFetcher.fetch` | one request when app and widget claim together |
| `librelinkup_fetch code=<trigger> code=<result>` | `LibreLinkUpFetcher.fetch`; result is `fetched`, `refused`, `signedOut` or a `LibreLinkUpError` raw value | the day's background and widget fetches |
| `widget_fetched_drained count=` | `LibreLinkUpSource.drainWidgetFetched`, when it stored points | widget fetches reaching the app |
| `sensor_connected`, `sensor_disconnected` | `SensorSource.connect`, on the link's events | reconnection |
| `sensor_restored count=<peripherals>` | `CentralSensorLink.willRestoreState` (iOS only, not tested) | relaunch for the sensor |
| `sensor_delivery ms=` | `SensorSource.store`, after the commit: now minus the latest reading's time | the sensor's time to store (6.3) |
| `snapshot_published ms=` | `GlucoseService.publish`, after the write and the reload request; nothing on a failed write | a deletion reaching the snapshot |
| `widget_timeline_built ms=` | `GlucoseTimelineBuilder.build` | widget reloads |

- One count per line: `LogField` has no labelled count, and `count=2 count=1 count=0` cannot be read. Two `code=` fields on one line are fine because their values come from disjoint sets (decision Q28).
- `ReadTrigger` (`WidgetShared`) names what set a read or fetch going. `GlucoseSources` passes `launch` from `init`, `appOpen` from `sceneBecameActive`, `backgroundTask` from `refreshInBackground` and `select` from `select`; the sources' own `connect` passes `connect`; LibreLinkUp's loop is `foreground`; Apple Health's observer and unlock are `observer` and `protectedData`; the widget is `widget`. `start()`, the protocol's, is `start(.appOpen)`, which only tests call. Without `launch`, a background wake's first read would show as an app open (decision Q27).
- The caller on `gate_claim` is `widget` when the trigger is `widget`, otherwise `app`.
- Every component that logs these takes `log: Log = Log(category: "glucose")`. Tests pass `LogLines().log` (`Tests/GlucoseTests/LogLines.swift`; a private copy in `MedataTests/GlucoseWidgetTests.swift`), whose `Log` observer keeps each line. `GlucoseDatabase.lines` is the ingestor's, and the suites build their sources with it so one recorder holds a test's lines in order. `expectLogFieldsOnly()` checks each line against `event=… (count|ms)=… flag=… code=…`.
- A `GlucoseService` made in a test must be kept in a local: its observation holds it weakly, so `_ = makeService()` stops publishing at once.
