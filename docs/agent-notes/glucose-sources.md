# Glucose: source selection and app wiring

The user chooses which connection gives `cgm` (sensor) readings, the sensor itself or LibreLinkUp; Apple Health runs beside either. `GlucoseSources` holds the three sources, starts them at launch, and is the only thing that may change the choice. Package source `Sources/Glucose/GlucoseSources.swift`; tests `Tests/GlucoseTests/GlucoseSourcesTests.swift`; the app's part is `startSources` in `Medata/App/AppData.swift`. The rules are [glucose, Sources](../../specs/glucose/requirements.md#3-sources) and the design's [Schedules](../../specs/glucose/design.md#schedules).

The sources themselves are in [glucose-health-librelinkup.md](glucose-health-librelinkup.md) and [glucose-sensor.md](glucose-sensor.md), and so is the *exemption* `select` sets.

Numbers such as 5.8 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/glucose/decision_log.md).

## GlucoseSources

- `@MainActor @Observable`. It holds the three concrete sources (`appleHealth`, `libreLinkUp`, `sensor`), since connecting is on the concrete types, and uses them as `any GlucoseSource` for everything else.
- `GlucoseSource` has `status` (`get async`) beside `statuses`; the three actors' `status` properties satisfy it.
- `status` starts as what `SourceStatusStore` holds for each source (`notConnected` when nothing is stored), so the last reading time shows before any source has answered. One task a source then sets the source's `status` and follows its `statuses` stream. `statuses` has one consumer, and this is it.
- `cgmConnection` is `GlucoseService.settings.cgmConnection`; `GlucoseSources` keeps no copy. `select` sets it through the service, which saves the settings and publishes the snapshot, so `libreLinkUpSelected` follows the selection. Setting `service.settings.cgmConnection` anywhere else changes the stored selection without stopping or starting a source; Glucose settings has to call `select`.
- `select` order: save the selection, `stop()` the one that lost it, set the exemption, `start()` the other. The sources read the selection from `UserDefaults`, so it is saved first. Selecting the connection already selected does nothing, the exemption included. After `stop()` the selection is read again: a second `select` made while the first waited sets the exemption and starts its source itself, so the first returns. Nothing tests the overlap; `stop()` cannot be held in a test.
- If the exemption cannot be written, the selection still changes and `exemption_not_set` is logged.
- `start()` runs Apple Health's `start()` and the selected connection's `start()` side by side (`async let`). `LibreLinkUpSource.start()` waits for a whole fetch when its schedule already exists, and Apple Health's first read can be long, so one after the other would let one source delay another (3.5).
- `launch()` runs `start()` in a task it keeps. `refreshInBackground()`, the background task's work, waits for that task, then runs `libreLinkUp.backgroundRefresh()`, which does nothing unless LibreLinkUp is selected and set up. A launch for the background task starts the sources too, so the task ends after what the launch began rather than while it reads.
- `sceneBecameActive()` is `start()`. Each source's `start()` already does what the schedule table gives an app open: Apple Health reads from its anchor, LibreLinkUp drains the widget-fetched file and fetches if the gate is open, the sensor connects only when no connection is being followed. On a foreground launch both run; the second finds the gate closed and the connection pending.
- The source that is not selected is not called at launch. Its `Not selected` state comes from its own `status`, which reads the selection.
- No failure path calls `select`, which is all that keeps the selection the user's (5.8).
- `healthWriters()` and `setProvenance(_:ofHealthWriter:)` pass Glucose settings through to the ingestor; a failure is logged and gives no writers.

## App

- `AppData.startSources` runs as the database opens: it makes one `GlucoseIngestor`, the three sources, makes `GlucoseSources` and calls `launch()`. When `Storage` threw, there are no sources and nothing is started. The background refresh task is registered after that in `MedataApp.init`, on every launch ([glucose-health-librelinkup.md](glucose-health-librelinkup.md)).
- The Bluetooth central is created synchronously in `init` (`BluetoothSensorLink.createCentral()`) only when the sensor is selected and paired. Otherwise it is created at the first search or connection, so a launch with no sensor asks for no Bluetooth access.
- `GlucoseSources` is in the environment on `RootTabs`, for Glucose settings.
- `onChange(of: scenePhase)` on the root view calls `sceneBecameActive()` at each `.active`. `onChange` does not fire for the phase the view starts with; the launch `start()` covers that.
- A task in `MedataApp.init` follows `UIApplication.protectedDataDidBecomeAvailableNotification`, opens the database where it is not open yet and calls `appleHealth.protectedDataBecameAvailable()` (4.3).
- A process launched before the first unlock has no sources until the database opens; `launch()` then runs as at any launch (see [platform-services.md](platform-services.md), Start-up).
- With no source set up, as in the simulator and the UI tests, launch makes no request and asks for no permission.

## Tests

- `GlucoseSourcesTests` uses the three real sources over the fakes of their own test files (`FakeHealthStore`, `StubTransport`, `FakeScheduler`, `Sleeper`, `FakeLink`, `FakeDecoder`, `FakeChannel`, `Recorded`), which are internal to the test target for that reason. What "started" means is then what the source did: a read, a request, a `connect`.
- What an earlier run left is written straight to the stores before the sources are made: the connected flag, a session in `MemoryCredentials`, the peripheral identifier.
- The test class is on the main actor and has its own `eventually`: the shared one is not isolated, and a condition that reads `GlucoseSources` cannot be sent to it.
- To make `ingest` throw for LibreLinkUp alone, a response carries a value of 0 mg/dL, which the client accepts and the ingestor's validation refuses.
- `StubTransport.hold()` keeps one request unanswered; a second `hold()` while one is held loses the first continuation, so release before holding again.
