# Glucose: source types, sensor state and the sensor source

The third source of readings: the user's Libre 3+ sensor, read directly over Bluetooth. Pairing, connecting, reconnecting and storing are built; turning what the sensor sends into readings is not, since its session and frame layout are [not yet designed](../../specs/glucose/design.md#not-yet-designed). Until then the app is built with `PendingSensorDecoder`, a paired sensor shows `Cannot read sensor`, and LibreLinkUp is the working connection. The rules are [glucose, Libre 3+ sensor](../../specs/glucose/requirements.md#6-libre-3-sensor).

Package sources in `Sources/Glucose/`: `GlucoseSource.swift` (the types every source shares), `SensorState.swift`, `SensorSource.swift`, `SensorLink.swift` (Bluetooth), `SensorDecoder.swift`; tests `SensorStateTests` and `SensorSourceTests` in `Tests/GlucoseTests/`. Storing is in [glucose-rules-ingestion.md](glucose-rules-ingestion.md).

Numbers such as 6.7 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/glucose/decision_log.md).

## Source types

- `SourceState`, `SourceStatus`, `SourceFailure`, `SensorState` and `SensorReadFailure` are `Codable`, so `SourceStatusStore` keeps a whole `SourceStatus` as JSON under `glucose.source.<id>.status`. The connected flag is `glucose.source.<id>.connected`.
- The sensor does not use the connected flag: whether it is paired is whether `glucose.sensor.peripheral` holds an identifier.
- The failure copy is `Medata/Pages/Settings/Glucose/SourceFailureCopy.swift`: a `line` on `SourceFailure` and on `SensorReadFailure`, each an exhaustive `switch`, so a new case does not compile without a line.

## What is public, against the design

The design declares `SensorLink`, `SensorDecoder`, `SensorChannel`, `LinkEvent`, `BluetoothState`, `SensorPairing`, `SensorEvent` and `SensorReadFailure` without `public`. They are public here: `SensorSource` is public and is given its link and decoder by the app, `SensorState.cannotRead` carries a `SensorReadFailure`, and Glucose settings calls `SensorState.derive`.

## Sensor state

- `derive` takes `SensorState.Inputs`. Bluetooth is two inputs, `bluetoothAccess` (`PermissionState`) and `bluetoothOff`, so the order of the denied and off rows can be tested; the link gives one `BluetoothState`, which the source splits.
- `sessionFailure` is the row-7 input. The source clears it when a reading is read, which is the row's "no reading has been read since".
- `lastReadingAt` is the time of the latest reading read from the sensor, the reading's own time, not the moment it arrived. The same value is the `since:` of the next session and `SourceStatus.lastReadingAt`. A batch of held readings alone therefore does not show `Connected`.
- `BluetoothState.unsupported` (the simulator) matches no row of its own and falls to `Searching`.

## Sensor source

- `SensorSource` is an actor. `statuses` keeps only the newest status (`bufferingNewest(1)`) and has one consumer. `status` and `inputs` can be read at any time; Glucose settings needs `inputs` to work the state out as time passes.
- Whether the sensor is the `cgm` connection is read from `GlucoseSettings(defaults:)` each time. Whoever changes the selection saves the setting before calling `stop()` or `start()`, or the published state is the old one.
- `start()` connects whatever the setting says; the caller starts only the selected connection. `confirm(_:)` connects only when the sensor is selected, so pairing while LibreLinkUp is selected reads nothing (5.8).
- The connection task calls `link.connect` again only after a `.disconnected`. A stream that ends any other way ends the task, and `start()` then does nothing until `stop()` has been called, because the finished task is still held.
- The session is a second task, so the connection task keeps seeing link events while the decoder runs. Both tasks are made inside the actor, so each event is handled on the actor with no hop.
- A batch that `ingest` refuses or cannot store ends the session as a thrown session does: `Cannot read sensor`, `unrecognised`. `lastReadingAt` does not move, so the next session asks for those readings again. An error that is not a `SensorReadFailure`, including an unreadable `sensorPairing` credential, is also shown as `unrecognised`.
- An empty batch is ignored and does not clear a failure.
- Every point is stored as `cgm` whatever provenance the decoder gave it (1.2).
- `ended` is `glucose.source.sensor.ended` in `UserDefaults`. `confirm` and `disconnect` clear it.
- `confirm` writes an empty `SensorPairing` under the `sensorPairing` credential, as JSON, replacing the earlier one. A session with no stored credential is given an empty `SensorPairing`. Nothing lets the decoder write the credential: what pairing keeps is not designed.
- `confirm` and `disconnect` forget the last reading time, the failure and `connectedSinceLaunch`: they describe the sensor that was paired.
- If the credential or the exemption cannot be written in `confirm`, the pairing still stands and the failure is logged (`sensor_pairing_not_stored`).
- `startPairing()` returns a stream that forwards `link.search()`. Dropping it ends the link's search and clears `searching`; a later search is not cleared by an earlier one ending.

## Bluetooth link

- `BluetoothSensorLink` and its channel are inside `#if os(iOS)` in `SensorLink.swift`, so `swift test` on the Mac never compiles them; `make debug` does. Nothing tests them. The name predicate, `SensorName.matches`, is outside the `#if` and has a test: a name starting `ABBOTT`.
- The central is created lazily, at the first `search()` or `connect(_:)`, with the restore identifier `rtob.MeData.sensor`. Creating the source does not ask for Bluetooth access.
- All of the link's state is used on one serial queue, which is also the central's delegate queue; that is why both classes are `@unchecked Sendable`.
- Each `search()` and `connect(_:)` has its own identifier, so a stream dropped late does not end the one that replaced it. A second `connect` finishes the first stream.
- `connect` takes the peripheral from the restored ones, or from `retrievePeripherals(withIdentifiers:)`. If the system does not know the identifier, nothing is connected and the state stays `Searching`; an unfiltered scan cannot run in the background.
- `.connected` is sent after every service's characteristics are found. When Bluetooth goes off the link sends `.disconnected` itself, since CoreBluetooth does not.
- The channel writes with a response when the characteristic allows it and waits for the acknowledgement; otherwise without. A characteristic that is not there throws `unrecognised`; a closed connection or a rejected write throws `refused`.

## Platform

- `CredentialStore` is the protocol `Credentials` conforms to. Code that keeps a secret takes `any CredentialStore`, and package tests pass one in memory, because the Keychain needs the app's entitlements.
- `GlucoseIngestor.exemptNextDelivery()` sets the exemption of 7.2 for whoever pairs, connects or changes the selection.
- `UserDefaults` is not `Sendable`: a test that passes its suite to the actor holds it `nonisolated(unsafe)`.

## In the app

`AppData` makes the `SensorSource` with `BluetoothSensorLink()`, `PendingSensorDecoder()` and `Credentials()`; see [glucose-sources.md](glucose-sources.md). `SensorSource.isPaired(in:)` and `BluetoothSensorLink.createCentral()` exist for that launch code.
