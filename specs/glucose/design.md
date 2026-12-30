# Glucose — Design

## Overview

Glucose is three sources feeding one ingestion step, one derivation of current glucose and trend, and the surfaces that show it: Home, Glucose settings and the widgets. Every source hands the ingestor a delivery of readings; the ingestor applies deduplication and the deleted-reading rule in one database transaction and writes readings through `Records`. Current glucose, trend and status are pure functions over readings, compiled once and used by the app and the widgets, so both give the same answer at the same instant. Widgets never open the database ([platform Decision 6](../platform/decision_log.md)): the app publishes a snapshot of recent readings to the shared container, and a widget that fetches from LibreLinkUp itself keeps what it fetched in a second file the app ingests at its next run.

Apple Health and LibreLinkUp are designed in full. The sensor source is designed up to the point where bytes from the sensor become readings; that step is listed under [Not yet designed](#not-yet-designed). Requirement numbers refer to [requirements.md](requirements.md).

## Architecture

### Modules

The LibreLinkUp client is the platform's `LibreLinkUp` module, so that the widget extension links it without the event log.

| Module | Holds | Depends on | Linked by |
| --- | --- | --- | --- |
| `WidgetShared` | Reading and display types, the pure rules (current glucose, trend, status, minute, unit conversion), the snapshot, the merge, the widget timeline plan, shared-container paths | — | app, widgets |
| `LibreLinkUp` | The LibreLinkUp client, its session in `Credentials`, the request gate, the widget-fetched file | `Platform`, `WidgetShared` | app (through `Glucose`), widgets |
| `Glucose` | Schema, ingestor, the source protocol and the three sources, source selection, settings, the glucose service that derives and publishes | `Platform`, `Records`, `WidgetShared`, `LibreLinkUp` | app |

- `WidgetShared` imports Foundation only. Its tests need no database, network or simulator.
- The widget extension links `Platform` for `Credentials` and `Log` only, and `Tokens` for the status colours. It never constructs `Storage`.
- Network requests are made only in `LibreLinkUp`. `Glucose` itself imports no networking API.
- `HealthKit` and `CoreBluetooth` are imported only in `Glucose`, each in one file, behind a protocol so the rest compiles and tests on macOS.

### Source files

| Path | Contents |
| --- | --- |
| `Sources/WidgetShared/GlucosePoint.swift` | `GlucosePoint`, `Provenance`, `Trend`, `GlucoseStatus`, `TargetRange`, `CurrentGlucose` |
| `Sources/WidgetShared/GlucoseRules.swift` | `current`, `trend`, `status`, `minute`, `mmol(fromMgPerDl:)` |
| `Sources/WidgetShared/GlucoseSnapshot.swift` | `GlucoseSnapshot`, `merged(with:)`, `SharedContainer` |
| `Sources/WidgetShared/GlucoseDisplay.swift` | `GlucoseDisplay`, `TimelinePlan` |
| `Sources/LibreLinkUp/LibreLinkUpClient.swift` | Requests, response decoding, `LibreLinkUpError` |
| `Sources/LibreLinkUp/LibreLinkUpSession.swift` | Session stored in `Credentials` |
| `Sources/LibreLinkUp/RequestGate.swift` | The shared request limit |
| `Sources/LibreLinkUp/LibreLinkUpFetcher.swift` | Session, then gate, then client, then points; used by app and widget |
| `Sources/LibreLinkUp/WidgetFetchedStore.swift` | The widget-fetched file |
| `Sources/Glucose/GlucoseSchema.swift` | Table creation |
| `Sources/Glucose/GlucoseIngestor.swift` | `Delivery`, `ingest` |
| `Sources/Glucose/GlucoseSource.swift` | `GlucoseSource`, `SourceID`, `SourceState`, `SourceStatus` |
| `Sources/Glucose/GlucoseSources.swift` | The three sources, the `cgm` connection choice |
| `Sources/Glucose/AppleHealthSource.swift`, `HealthStore.swift` | Apple Health source; the HealthKit seam |
| `Sources/Glucose/LibreLinkUpSource.swift` | LibreLinkUp source: connect, fetch schedule |
| `Sources/Glucose/SensorSource.swift`, `SensorLink.swift`, `SensorDecoder.swift`, `SensorState.swift` | Sensor source; the Bluetooth link; the held decoding seam; the state table of 6.6 |
| `Sources/Glucose/GlucoseSettings.swift` | Hold window, target range, `cgm` connection |
| `Sources/Glucose/GlucoseService.swift` | Current glucose for any instant, observation, snapshot publishing |

### Data flow

```text
Apple Health ──┐
LibreLinkUp ───┼─► Delivery ─► GlucoseIngestor ─► Records (readings) ─► GlucoseService ─► Home, Settings
Sensor ────────┘                 one transaction        + glucose tables            │
                                       ▲                                           ▼
widget fetch ─► widget-fetched file ───┘ (drained by the app)              snapshot file ─► widgets
```

- A source never writes to the database; it only produces a `Delivery`. The ingestor is the only writer of readings other than hand entry, which `Records` writes ([records 6.2](../records/requirements.md#6.2)).
- Each source runs in its own task. The only thing two sources share is the database's single writer, held for one short transaction per delivery (3.5).
- `GlucoseService` reads through a GRDB `ValueObservation`, so a reading stored, changed or deleted by any route reaches Home, the snapshot and the widget reload request by one path (7.5, 10.2, 11.2).

### Schedules

| Trigger | Apple Health | LibreLinkUp | Sensor |
| --- | --- | --- | --- |
| App open (scene becomes active) | Anchored read (4.2) | Drain the widget-fetched file, then fetch if the gate is open (5.3) | Reconnect if not connected |
| App in the foreground | Observer query delivers | A task sleeps until the gate next opens, fetches, repeats (5.3) | Notifications as the sensor sends them |
| Background | HealthKit background delivery, `immediate` frequency (4.2) | `BGAppRefreshTask` `rtob.MeData.glucose.refresh`, earliest begin date set to the gate's next opening; drains the widget-fetched file first (5.3) | `bluetooth-central` background mode with state restoration (6.2, 6.4) |
| Widget timeline reload | — | Fetch if selected and the gate is open (11.5) | — |
| Protected data becomes available | Anchored read (4.3) | — | — |

LibreLinkUp and the sensor run only while selected as the `cgm` connection (3.1, 5.8). `GlucoseService` and `GlucoseSources` are created as the database is opened, which `MedataApp.init` does at launch, and `MedataApp.init` registers the background task, so all three sources work on a background launch with no scene. The task is registered on every launch, one that could not open the database included, where it does nothing unless the database can be opened by then ([platform design](../platform/design.md#platform-module)). It waits for the launch's start, and LibreLinkUp runs one cycle at a time, so the task ends after any fetch in flight rather than while it runs.

## Components and Interfaces

### Shared types and rules (`WidgetShared`)

```swift
public enum Provenance: String, Codable, Sendable { case cgm, bgl }
public struct GlucosePoint: Codable, Sendable, Equatable {
    public let time: Date
    public let mmol: Double          // one decimal place
    public let provenance: Provenance
    public let seq: Int64?           // the stored reading's identity; nil for a point a widget fetched
}
public enum Trend: String, Codable, Sendable {
    case fallingFast, falling, fallingSlowly, steady, risingSlowly, rising, risingFast
}
public enum GlucoseStatus: Sendable { case low, inRange, high }
public struct TargetRange: Codable, Sendable, Equatable { public let lower, upper: Double }
public struct CurrentGlucose: Sendable, Equatable {
    public let point: GlucosePoint
    public let trend: Trend?
}

public enum GlucoseRules {
    public static func mmol(fromMgPerDl value: Double) -> Double
    public static func minute(of time: Date) -> Int64
    public static func current(_ points: [GlucosePoint], holdWindow: TimeInterval, at instant: Date) -> GlucosePoint?
    public static func trend(_ points: [GlucosePoint], at instant: Date) -> Trend?
    public static func status(_ mmol: Double, in range: TargetRange) -> GlucoseStatus
}
```

| Rule | Mechanism | Criteria |
| --- | --- | --- |
| Unit conversion | `(value / 18.0182 * 10).rounded(.toNearestOrAwayFromZero) / 10`. Called once, where a response is decoded, before the point exists. | 1.3 |
| Minute | `floor((milliseconds since 1970 + 30 000) / 60 000)`, so a reading exactly between two minutes belongs to the later. | 2.1 |
| Comparison of values | In whole tenths, `Int((mmol * 10).rounded())`. Disputed is a difference of more than 3 tenths. | 2.3 |
| Current glucose | Points timed after `instant` are dropped. The latest `bgl` point with `instant − holdWindow ≤ time ≤ instant` wins; otherwise the latest point of either provenance; otherwise nil. | 8.1, 8.4 |
| Trend | Points with `instant − 30 min ≤ time ≤ instant`. The `cgm` points are used if there are at least two and the last is at least 10 minutes after the first; otherwise the `bgl` points on the same test; otherwise nil. Slope is ordinary least squares of mmol/L on minutes. Magnitude below 0.056 is steady; below 0.111 slowly; below 0.166 plain; otherwise fast; the sign gives rising or falling. | 8.5, 8.6 |
| Status | Below `lower` is low, above `upper` is high, otherwise in range. | 9.3 |

`GlucoseDisplay` turns a `CurrentGlucose?` and a `TargetRange` into what a surface draws: the value text to one decimal place, the provenance text `cgm` or `bgl` as stored (1.5), the reading time for the age, the trend's SF Symbol name and the status. With no reading it is `—` and nothing else (10.3, 11.3). Home and every widget layout draw from this one value (8.3, 11.1). The status maps to `glucoseLow`, `glucoseInRange` or `glucoseHigh` in `Tokens`; nothing else reads the status (9.4, 9.6).

**Trend symbols and age (8.6, 10.1, 11.1).** One SF Symbol per trend state, the same on Home, Glucose settings and the widgets: `arrow.down.to.line` falling fast, `arrow.down` falling, `arrow.down.right` falling slowly, `arrow.right` steady, `arrow.up.right` rising slowly, `arrow.up` rising, `arrow.up.to.line` rising fast. A reading's age is the system's relative date text for its time, so a widget's age moves without a reload.

### Ingestion (`Glucose`)

```swift
public enum SourceID: String, Sendable, Codable { case manual, appleHealth, libreLinkUp, sensor }

public struct IncomingReading: Sendable {
    public let point: GlucosePoint
    public let healthSampleID: UUID?      // Apple Health only
}
public struct Delivery: Sendable {
    public let source: SourceID
    public let readings: [IncomingReading]
    public let healthAnchor: Data?        // Apple Health only: the anchor that follows this batch
    public let healthWriters: [HealthWriter]
}
public struct IngestResult: Sendable, Equatable { public let stored, refused, disputed: Int }

public struct GlucoseIngestor: Sendable {
    public init(storage: Storage, eventLog: EventLog)   // the app's one EventLog (records design)
    public func ingest(_ delivery: Delivery) throws -> IngestResult
}
```

`ingest` runs one write transaction. Any throw rolls all of it back, so a delivery is stored whole or not at all, and nothing a source remembers (the health anchor, the exemption) moves without the readings.

| Step | Action | Criteria |
| --- | --- | --- |
| 1 | Validate: every value finite and above 0, every time valid. One bad reading throws `unrecognised`; nothing is stored. | 3.3 |
| 2 | For `libreLinkUp` and `sensor`: if `exempt_next_delivery` is clear, drop every reading timed at or before the latest deletion (`cgm_delivered_through`). Dropped readings are not compared with stored ones. | 7.1, 7.2 |
| 3 | Sort by time. For each `cgm` reading, look for a stored `cgm` reading whose minute (the rule above) is the same, by a read of `reading_kind_time` over the two minutes either side. If there is one, refuse the new reading; if the stored value differs by more than 3 tenths, mark the stored one disputed, with a `glucose_reading` row. Otherwise insert the reading through `Records`. A second reading for one minute inside the same delivery meets the first as a stored one. | 2.1, 2.2, 2.3, 1.4 |
| 4 | For each `bgl` reading from Apple Health: skip it if a `glucose_reading` row holds its `health_sample_id`; otherwise insert the reading and a row with that identifier. | 2.4, 2.5 |
| 5 | For `libreLinkUp` and `sensor`: clear `exempt_next_delivery`. A delivery with no reading leaves it ([Q23](decision_log.md)). | 7.2 |
| 6 | For `appleHealth`: store `healthAnchor` and upsert `healthWriters`. | 4.2, 4.5 |

- The ingestor only inserts readings and marks one disputed in its own table. It has no update or delete of a reading (1.4).
- A reading's time is its own time; its minute is worked out by the rule above when it is compared and is stored nowhere (2.1, [Q1](decision_log.md)). The ingestor is the only writer of `cgm` readings and compares and inserts inside one transaction, so no index is needed to keep one reading a minute.
- `exempt_next_delivery` is set by `GlucoseSources` when the user connects LibreLinkUp, pairs a sensor or changes the `cgm` connection (7.2).
- `RecordDeletion`, which every deletion goes through, calls `GlucoseIngestor.noteDeletion` in its transaction, before the rows go: `cgm_delivered_through` becomes the time of the latest `cgm` reading in the scope, if later than the stored one ([Q30](decision_log.md)). Nothing else moves it.
- Nothing else is stored about a refused or deleted reading. Deleting a reading removes its `glucose_reading` row by foreign-key cascade, and with it the disputed mark (7.4).

### Sources (`Glucose`)

```swift
public protocol GlucoseSource: Sendable {
    var id: SourceID { get }
    func start() async         // begin reading; safe to call again
    func stop() async          // stop reading; keep credentials or pairing (5.8)
    func disconnect() async    // stop, then remove credentials or pairing; readings stay (3.4)
    var statuses: AsyncStream<SourceStatus> { get }
}

public enum SourceState: Sendable, Equatable {
    case notConnected
    case notSelected                       // 5.8
    case working
    case noReadingsReceived                // Apple Health, 4.4
    case notWorking(SourceFailure)
    case sensor(SensorState)               // the table of 6.6
}
public struct SourceStatus: Sendable, Equatable {
    public let state: SourceState
    public let lastReadingAt: Date?        // 12.1
    public let lastSuccessAt: Date?        // LibreLinkUp: last successful fetch (5.6, 12.2)
}

@MainActor @Observable public final class GlucoseSources {
    public private(set) var status: [SourceID: SourceStatus]
    public private(set) var cgmConnection: CgmConnection          // .sensor | .libreLinkUp
    public func select(_ connection: CgmConnection) async         // user only (5.8)
    public func sceneBecameActive() async
    public func launch()                        // start at launch, in a task the background task waits for
    public func refreshInBackground() async     // the background refresh task's work (5.3)
    public let appleHealth: AppleHealthSource
    public let libreLinkUp: LibreLinkUpSource
    public let sensor: SensorSource
}
```

- Each source is built with the `GlucoseIngestor` and calls `ingest` itself. A new source is a new conformer and a `SourceID` case; the ingestor, the rules and the surfaces do not change.
- Connecting is source-specific and is on the concrete type: `appleHealth.connect()`, `libreLinkUp.connect(email:password:)`, `sensor.startPairing()` and `sensor.confirm(_:)`.
- `select` stops the source that loses the selection, sets `exempt_next_delivery`, and starts the other if it is set up. Nothing else calls it, and no failure path changes `cgmConnection` (5.8). At launch, `start` is called only on the selected one of LibreLinkUp and the sensor, and on Apple Health whenever it is connected (3.1).
- `SourceState` has no case for connected without a verdict: a connected source is `working`, `noReadingsReceived` or `notWorking` with a reason (3.2).
- `status` is observable, so Glucose settings follows it while showing (12.3). Each source keeps its last status in `UserDefaults.standard` under `glucose.source.<id>.*` so that a relaunch shows the last reading time at once.

`SourceFailure` is a closed enum. Each case has one line of copy in [platform/visual/](../platform/visual/MASTER.md).

| Case | Raised by | Criteria |
| --- | --- | --- |
| `unrecognised` | Any source: a response or sample not in the expected form | 3.3 |
| `signInRejected` | LibreLinkUp rejects the stored email and password | 5.7 |
| `accountStepPending` | LibreLinkUp asks for terms, privacy or email confirmation in its own app | 5.1 |
| `followsNoOne`, `followsSeveral` | Connecting LibreLinkUp | 5.2 |
| `tooFrequent` | LibreLinkUp signals the request rate | 5.5, 5.6 |
| `updateRequired` | LibreLinkUp refuses the client version | 5.6 |
| `unreachable` | Network failure or timeout | 5.6 |
| `credentialsUnavailable` | `Credentials.get` throws | 5.6 |
| `healthUnavailable` | A HealthKit query fails for a reason other than the phone being locked | 3.2 |

#### Apple Health

`HealthStore` is a protocol over the four HealthKit calls used: request read authorisation, enable background delivery, run an observer query, run an anchored query. `AppleHealthSource` is written against it; the conformer over `HKHealthStore` is the only file importing HealthKit.

| Element | Design | Criteria |
| --- | --- | --- |
| Connect | `requestAuthorization(toShare: [], read: [bloodGlucose])`; set `glucose.source.appleHealth.connected`; clear the stored anchor; run the first read. Nothing is ever shared to HealthKit. | 4.1, 4.6 |
| First read | Anchored query with no anchor and a predicate of samples starting in the previous 90 days. | 4.1 |
| Later reads | Anchored query from the stored anchor, no date predicate. Run by the observer query's update handler, at every app open, and when protected data becomes available. | 4.2, 4.3 |
| Background | `enableBackgroundDelivery(for: bloodGlucose, frequency: .immediate)`. The observer's completion handler is called after `ingest` returns or throws. | 4.2 |
| Read once | The new anchor is part of the `Delivery` and is stored in the ingest transaction. A failed or interrupted ingest leaves the old anchor, and the same samples are delivered again. | 4.2 |
| Locked phone | A query failing with `errorDatabaseInaccessible` changes no state and stores no anchor. The read is repeated on `protectedDataDidBecomeAvailable` and at app open; the anchor guarantees nothing is skipped. | 4.3 |
| Sample to reading | Time is the sample's start date. Value is read from HealthKit in mmol/L and rounded to one decimal place. Provenance is the writer's setting at the moment of reading. | 1.1, 1.2 |
| Writers | A writer is the sample's `sourceRevision.source`, keyed by bundle identifier and shown by name. A writer first seen is added as `cgm`. Changing a writer updates only its row. | 4.5 |
| Deleted samples | The anchored query's deleted objects are ignored. | Non-goal |
| State | `noReadingsReceived` until the first sample has ever been delivered; `working` after; `PermissionNotice` shows the same line ([platform 3.7](../platform/requirements.md#3.7)). HealthKit does not reveal read denial, so no denied state exists. | 4.4 |
| Disconnect | Stop the queries, disable background delivery, clear the connected flag and the anchor. Writers and readings stay. | 3.4 |
| Deleted readings | A sample is delivered once per anchor. Only the reconnect of 4.6, which clears the anchor, reads it again. | 7.3 |

#### LibreLinkUp

`LibreLinkUpClient` is a stateless struct over an injected transport (`URLSession` in production, a stub in tests).

| Request | Use | Response handling |
| --- | --- | --- |
| `POST {host}/llu/auth/login` | Sign in with email and password | Redirect to a regional host: repeat once there and keep the host. Token, its expiry and the user identifier become the session. Status 4: `accountStepPending`. Rejected: `signInRejected`. |
| `GET {host}/llu/connections` | Count the people followed; take the one patient identifier | 0: `followsNoOne`. More than 1: `followsSeveral`. |
| `GET {host}/llu/connections/{patient}/graph` | Readings: the latest measurement and the history | Every entry becomes a `cgm` point: time from `FactoryTimestamp` parsed as UTC with `en_US_POSIX`, value from `ValueInMgPerDl` through `mmol(fromMgPerDl:)`. Any entry that does not parse fails the whole response as `unrecognised`. |

Every request carries the fixed headers `product`, `version` and, when signed in, `Authorization` and `account-id` (the SHA-256 of the user identifier). The header values and the first host are constants in `LibreLinkUpClient.swift`. Nothing else is sent ([platform 2.4](../platform/requirements.md#2.4)). The API contract is the one recorded on the `archive/research` tag ([docs/agent-notes/research-branch-evidence.md](../../docs/agent-notes/research-branch-evidence.md)).

| Response | Result |
| --- | --- |
| HTTP 429 or 430, or a Cloudflare 1015 page | `tooFrequent`; slow mode (5.5) |
| HTTP 401 on a readings request | A forced sign-in: see the fetch table |
| HTTP 403 with status 920 | `updateRequired` |
| Any other status, or a body that does not decode | `unrecognised` (3.3) |
| Transport error or 15 s timeout | `unreachable` |

`CredentialKey` gains `libreLinkUpEmail`, `libreLinkUpPassword` and `libreLinkUpSession`. The session is one JSON string: token, expiry, host, hashed account identifier, patient identifier. Nothing about the account is kept outside `Credentials` ([platform 3.1](../platform/requirements.md#3.1)).

| Flow | Design | Criteria |
| --- | --- | --- |
| Connect | Sign in, then `connections`. Only when both succeed are the email, password and session stored and the state set to `working`; on any failure nothing is stored and the sheet shows the failure. This sequence is the request of 5.1 and makes no readings request. Connecting clears slow mode and sets `exempt_next_delivery`. | 5.1, 5.2, 5.5, 7.2 |
| Fetch | `LibreLinkUpFetcher.fetch()`: read the session; with none, or a sign-in needed, return. Claim the gate; if refused, return. Request `graph`; return the points ([Q26](decision_log.md)). The app passes them to `ingest` as one delivery. | 5.3, 5.4 |
| Forced sign-in | A 401 on `graph` is recorded in the gate. The app then signs in again with the stored email and password and stores the session; the readings are requested at the next gate opening, not at once. If that sign-in is rejected: delete the session, state `signInRejected`, no further fetch until the user connects again. | 5.4, 5.5, 5.7 |
| Failure | The stored readings are untouched. The status keeps `lastSuccessAt` and takes the failure. The next scheduled fetch tries again. | 5.6 |
| Not selected | `stop()` cancels the foreground task and the background task request; the session and credentials stay; state `notSelected`. | 5.8 |
| Disconnect | Stop; delete the three credential keys, the widget-fetched file and slow mode. | 3.4 |

```swift
public struct RequestGate: Sendable {
    public init(directory: URL)                    // SharedContainer.glucose
    public func claim(now: Date) -> Bool           // true: the caller may send one readings request
    public func nextOpening(now: Date) -> Date
    public func recordForcedSignIn(now: Date)
    public func recordTooFrequent()
    public func reset()                            // on connect
}
```

- State is one file, `gate.json`: `lastRequestAt`, `interval` (300 s, or 900 s in slow mode) and the times of forced sign-ins in the last hour, and whether a sign-in is needed. `recordForcedSignIn` sets that; the app clears it when it has stored a new session, and `reset` clears it. While it is set, `LibreLinkUpFetcher` sends nothing and claims no slot, and the app signs in at its next cycle before it fetches, so one refused session is one forced sign-in whoever received the 401 (5.5, [Q27](decision_log.md)).
- `claim` takes an exclusive `flock` on `gate.lock`, reads the state, refuses if `now < lastRequestAt + interval` or if `lastRequestAt` is in the future, otherwise writes `lastRequestAt = now` and releases the lock. The lock is held for that read and write only, never across a request. The app and the widget extension call the same function on the same file, so their requests count together (5.4, 11.5).
- A slot is spent when it is claimed, whether or not the request then succeeds.
- `recordTooFrequent`, and the second `recordForcedSignIn` inside an hour, set `interval` to 900 s. Only `reset` returns it to 300 s (5.5).

#### Sensor

The sensor is the FreeStyle Libre 3+ and no other; nothing here is generalised for a second sensor. The source is three parts. The first two are designed here; the third is a seam, because what the Libre 3+ sends is not yet written down.

| Part | Role |
| --- | --- |
| `SensorSource` | Pairing, selection, state, and turning decoded readings into deliveries |
| `SensorLink` | The Bluetooth central: search, connect, reconnect, restoration. The only file importing CoreBluetooth. |
| `SensorDecoder` | Turns what the sensor sends into readings. Its one conformer, `Libre3Decoder`, is [not yet designed](#not-yet-designed). |

```swift
public struct FoundSensor: Sendable, Identifiable { public let id: UUID; public let name: String }

protocol SensorLink: Sendable {
    func search() -> AsyncStream<FoundSensor>            // foreground only
    func connect(_ id: UUID) -> AsyncStream<LinkEvent>   // .bluetooth(state), .connected(channel), .disconnected
}

protocol SensorDecoder: Sendable {
    /// Runs one session over an open connection: whatever exchange the sensor needs,
    /// then live readings as they are produced and the readings held for `since` onwards.
    func session(on channel: SensorChannel, pairing: SensorPairing, since: Date?)
        -> AsyncThrowingStream<SensorEvent, Error>
}
enum LinkEvent: Sendable { case bluetooth(BluetoothState), connected(SensorChannel), disconnected }
enum BluetoothState: Sendable { case poweredOn, poweredOff, unauthorised, unsupported }

/// The open connection to the Libre 3+, as the decoder uses it. Made by `SensorLink`,
/// so the decoder imports no CoreBluetooth. A characteristic is named by its UUID string.
protocol SensorChannel: Sendable {
    func write(_ data: Data, to characteristic: String) async throws
    func notifications(from characteristic: String) -> AsyncStream<Data>
}

/// What is kept from pairing a Libre 3+ so that a later session can resume, stored whole
/// under the `sensorPairing` credential. Its content is `Libre3Decoder`'s to define.
struct SensorPairing: Codable, Sendable { var content: Data }

enum SensorEvent: Sendable { case readings([GlucosePoint]), ended }
enum SensorReadFailure: Error, Sendable { case unrecognised, refused }
```

| Element | Design | Criteria |
| --- | --- | --- |
| Pairing | `startPairing()` requests Bluetooth access by creating the central, then scans with no service filter. Each peripheral whose announced name matches the sensor's is published as a `FoundSensor` under that name. `confirm(_:)` stores the peripheral identifier in `UserDefaults.standard`, replaces any earlier pairing and its `sensorPairing` credential, sets `exempt_next_delivery`, and connects while the sensor is the `cgm` connection ([Q24](decision_log.md)). An unfiltered scan runs only in the foreground, which is the rule of 6.1. | 6.1, 6.9, 7.2 |
| Reading | On `.connected`, `SensorSource` starts `decoder.session`. Each `.readings` batch becomes one `Delivery` with source `sensor` and provenance `cgm`, ingested at once. No network API is reachable from `Glucose`. | 6.2, 1.2 |
| Latency | A notification wakes the app; decode and one ingest transaction run inside the Bluetooth wake. No timer, batch or queue sits between the notification and `ingest`. | 6.3 |
| Reconnect | After every disconnect, `connect` is issued again for the stored identifier and left pending; it completes when the sensor is in range, with the app suspended. | 6.4 |
| Relaunch | The central is created with a restore identifier in `MedataApp.init` when a sensor is paired and selected, so a restoration launch finds its delegate. `willRestoreState` yields the peripheral and the session starts again. | 6.4 |
| Break | Each session is started with `since:` set to the last reading time read from the sensor; what the decoder returns for the break is ingested as any delivery. | 6.5 |
| Cannot read | A session that throws stores nothing; the state is `cannotRead` with the failure. The link stays up and a new session is tried at the next connection. Other sources are not touched. | 6.7, 3.5 |
| Ended | `.ended` sets `ended` for the paired identifier and stops reconnecting. Pairing a new sensor clears it. | 6.8 |
| Not selected | `stop()` cancels the connection and any pending connect; the identifier and `sensorPairing` stay. | 5.8 |
| Disconnect | Stop; remove the identifier and `sensorPairing`. | 3.4 |
| Vendor's app | Nothing in the source calls or needs it. | 6.10 |
| Until `Libre3Decoder` exists | The app is built with a decoder whose session throws `SensorReadFailure.unrecognised`, so a paired sensor shows `Cannot read sensor` and stores nothing; LibreLinkUp is the working `cgm` connection meanwhile. | 6.7 |

`SensorState.derive` is a pure function of the inputs below; the first matching row applies. Glucose settings evaluates it inside a `TimelineView` ticking every 10 seconds, so `connected` becomes `noSignal` with no event (6.6, 12.3).

| Order | Condition | State |
| --- | --- | --- |
| 1 | A pairing search is running | `Searching` |
| 2 | No identifier stored | `Not paired` |
| 3 | LibreLinkUp is the `cgm` connection | `Not selected` |
| 4 | Bluetooth authorisation denied | Bluetooth access denied, through `PermissionNotice` |
| 5 | Bluetooth powered off | `Bluetooth off` |
| 6 | `ended` is set | `Sensor ended` |
| 7 | The latest session threw and no reading has been read since | `Cannot read sensor` |
| 8 | A reading was read in the last 3 minutes | `Connected` |
| 9 | Not connected since launch | `Searching` |
| 10 | Otherwise | `No signal` |

### Glucose service

```swift
public struct GlucoseSettings: Codable, Sendable, Equatable {
    public var holdWindowMinutes: Int      // 5...30 step 5, default 15 (8.2)
    public var target: TargetRange         // lower 3.0...6.0, upper 6.1...15.0, default 3.9...10.0 (9.1, 9.2)
    public var cgmConnection: CgmConnection  // LibreLinkUp until the user chooses (Q22)
}

@MainActor @Observable public final class GlucoseService {
    public init(storage: Storage, eventLog: EventLog, defaults: UserDefaults, container: URL, reloadWidgets: @escaping @Sendable () -> Void)
    public private(set) var recent: [GlucosePoint]       // what current glucose and trend need now
    public private(set) var disputedCount: Int           // 2.3
    public var settings: GlucoseSettings                 // stored in UserDefaults.standard
    public func current(at instant: Date) -> CurrentGlucose?          // from `recent`, for now
    public nonisolated func current(at instant: Date, in db: Database) throws -> CurrentGlucose?   // any instant
}
```

| Element | Design | Criteria |
| --- | --- | --- |
| One definition | Both `current` functions load points and call `GlucoseRules`. The database form loads the readings of the 30 minutes before the instant and the latest reading at or before it; `MedataKit` calls it for dosing and passes the result in as a value. No other code selects a current reading. | 8.1, 8.3 |
| Observation | One `ValueObservation` over the readings of the last 3 hours, the latest `cgm` and the latest `bgl` reading of any age, the disputed count and the latest deletion. It fires on any write, edit or deletion. | 7.5, 10.2 |
| Publishing | On every observation change and every settings change: build the `GlucoseSnapshot`, write it, call `reloadWidgets`. The app passes `WidgetCenter.shared.reloadAllTimelines`. | 9.2, 11.2 |
| Settings | Setters clamp to the ranges and steps above. A change touches no record. | 8.2, 9.2 |
| Background | The service is created in `MedataApp.init`, so the snapshot is published when a sensor reading is stored with no scene. | 11.2 |

### Snapshot and widget-fetched file (`WidgetShared`, `LibreLinkUp`)

Both files are JSON in `SharedContainer.glucose`, the `glucose/` directory of the App Group container, written with an atomic replace and file protection `completeUntilFirstUserAuthentication`. Each has one writer.

| File | Writer | Reader | Contents |
| --- | --- | --- | --- |
| `snapshot.json` | app | widgets | `GlucoseSnapshot` |
| `widget-fetched.json` | widgets | widgets, app | Points a widget fetched, each timed after `cgmDeliveredThrough` when written |
| `gate.json`, `gate.lock` | app, widgets, under the lock | app, widgets | `RequestGate` state |

```swift
public struct GlucoseSnapshot: Codable, Sendable, Equatable {
    public let version: Int
    public let points: [GlucosePoint]          // last 3 hours, plus the latest cgm and latest bgl of any age
    public let holdWindowMinutes: Int
    public let target: TargetRange
    public let libreLinkUpSelected: Bool
    public let cgmDeliveredThrough: Date?
    public func merged(with fetched: [GlucosePoint]) -> [GlucosePoint]
}
```

- `merged` adds a fetched point only when its time is after `cgmDeletedThrough` and its minute holds no `cgm` point already. This is the ingestor's rule applied to the same inputs, so what a widget shows from a fetch is what the app will store (8.3, 11.5).
- When the app drains `widget-fetched.json`, the points later than the latest deletion whose minute holds no reading go to `ingest` as a `libreLinkUp` delivery ([Q25](decision_log.md)). The file holds the 12 hours before its latest point, as far as the service's own history goes. `merged` ignores what is at or before `cgmDeletedThrough`, so a reading the user deletes does not reappear from the file (7.5).
- A snapshot whose `version` is not the build's reads as no reading.

### Widgets (`MedataWidgets`)

| Widget | Kind | Families | Layout of 11.1 |
| --- | --- | --- | --- |
| `GlucoseWidget` | `rtob.MeData.widget.glucose` | `accessoryCircular`, `accessoryRectangular`, `systemSmall` | Lock Screen circular; Lock Screen rectangular; Home Screen small and StandBy |
| `GlucoseChartWidget` | `rtob.MeData.widget.glucose.chart` | `accessoryRectangular` | Lock Screen rectangular with chart |

Both use one `TimelineProvider`, `GlucoseTimelineProvider`, and one entry type carrying a `GlucoseDisplay` and, for the chart, the `cgm` points of the 3 hours before the entry.

| Element | Design | Criteria |
| --- | --- | --- |
| Timeline build | Read `snapshot.json`. If `libreLinkUpSelected`, call `LibreLinkUpFetcher.fetch()`; on points, write them to `widget-fetched.json`. Merge. Build entries from `TimelinePlan`. A failed or refused fetch changes nothing and shows nothing. | 11.2, 11.5, 11.7 |
| Widget session | The widget reads `libreLinkUpSession` only. On a 401 it records the forced sign-in in the gate and stops; the app signs in again. The widget makes no other request. | 11.5 |
| Entries | `TimelinePlan.entries(points:settings:now:chart:)` evaluates `GlucoseRules` at `now` and at each following whole minute for 31 minutes, and emits an entry wherever the result differs from the entry before: the hold window ending, the trend changing or becoming absent. The chart layout also gets an entry every 5 minutes for 3 hours. | 11.4 |
| Age | Drawn from the reading time with the system's self-updating relative date text, so it advances with no entry and without the app. | 11.4 |
| Reload policy | `.after(gate.nextOpening)` while LibreLinkUp is selected; otherwise `.atEnd`. | 11.5 |
| Colour | `widgetRenderingMode == .fullColor`: the value takes the status token. Any other mode: no colour is set and nothing is added. | 9.4, 9.5 |
| Refresh control | `Button(intent: RefreshGlucoseIntent())` labelled with `Image(systemName: "arrow.clockwise")` only. In `accessoryCircular` the button wraps the whole content. The intent is declared in `MedataWidgets`, runs in the extension and returns at once; the system then rebuilds the timeline, which reads the snapshot the app wrote at its last store. | 11.6 |
| Fallback | A layout that the device check shows cannot carry the button uses `widgetURL(medata://graph)` and no button. | 11.6 |
| Small layout | Three `Link`s to `Destination.entry(.intake).url`, `.entry(.insulin).url` and `.capture.url` ([platform design](../platform/design.md), Router), so the app opens each as it opens any link, with no App Intent involved. `systemSmall` carries `Link`s as well as `widgetURL` ([Linking to specific app scenes from your widget](https://developer.apple.com/documentation/widgetkit/linking-to-specific-app-scenes-from-your-widget-or-live-activity)). Each label is its emoji from [glucose-widget.md](../platform/visual/pages/glucose-widget.md) on a capsule that fills the link, so the whole capsule is the tap target, with `accessibilityLabel` `Carbs`, `Insulin` or `Capture`. | 11.1 |
| No reading | `—` alone; the refresh control stays. | 11.3 |
| Copy | The views have no text but the value, age, provenance and the buttons' emoji. | 11.7 |

### Pages (app target)

| Path under `Pages/` | Page | Kind |
| --- | --- | --- |
| `Home/` | Home | tab |
| `Settings/Glucose` | Glucose settings | pushed |
| `Settings/Glucose/LibreLinkUpSignIn` | LibreLinkUp sign-in | sheet |
| `Settings/Glucose/SensorPairing` | Sensor pairing | sheet |

| Page | Design | Criteria |
| --- | --- | --- |
| Home | `HomePage` draws, top to bottom: the glucose header from `GlucoseDisplay`; the views dosing's design supplies for Home; the 2 × 2 grid. A developer-mode slot follows, empty unless `DeveloperMode.isOn`. | 10.1, 10.5, 10.7 |
| Home header | Wrapped in `TimelineView(.everyMinute)`; each tick calls `service.current(at:)` with the tick's date, so the age advances and a hold window ends on time. The header is a button calling `router.select(.graph)`. | 10.2, 10.4 |
| Home grid | Four buttons calling `router.open(.entry(.intake))`, `.entry(.insulin)`, `.entry(.glucose)`, `.entry(.activity)`. | 10.6 |
| Glucose settings | One `Form` with these sections and no others: `cgm` connection picker; Apple Health; LibreLinkUp; Sensor; Apple Health writers; hold window stepper; target range; disputed count. Each source section shows its state, last reading time and one connect or disconnect action; LibreLinkUp adds its last successful fetch. | 12.1, 12.2, 12.4 |
| Live state | The page reads `GlucoseSources.status` and `GlucoseService`; both are observable. | 12.3 |
| Sign-in sheet | Email and password fields and one action. The fields are passed to `connect(email:password:)` and are not kept by the view. The sheet closes on success and shows the failure otherwise. | 5.1, 5.2 |
| Pairing sheet | Lists `FoundSensor` names as they are found; tapping one confirms it. Closing the sheet ends the search. | 6.1 |

The glucose value in its status colour is the shared element of [visual/components.md](../platform/visual/components.md): `Shared/Components/GlucoseValueText` in the app, built from `GlucoseDisplay`; Records uses it for its rows ([records 9.9](../records/requirements.md#9.9)). The widget views build the same from `GlucoseDisplay` in `MedataWidgets`.

### Capabilities

| Item | Value |
| --- | --- |
| Entitlements, app | HealthKit; HealthKit background delivery |
| `UIBackgroundModes` | `fetch`, `bluetooth-central` |
| `BGTaskSchedulerPermittedIdentifiers` | `rtob.MeData.glucose.refresh` |
| Lint | The network rule of the platform Build table permits `LibreLinkUp` in place of `Glucose` |
| Logging | Category `glucose`. Events carry counts, durations and failure codes through `LogField`; no reading, time of a reading or account detail ([platform 2.5](../platform/requirements.md#2.5)). |

## Data Models

### Interface required from Records

The records design owns the `reading` table ([records design](../records/design.md), set-wide Decision 4). Glucose needs the following from it and assumes nothing else.

| Need | Used for |
| --- | --- |
| A reading holds: identity (`seq`), time, value in mmol/L to one decimal place, provenance (`kind`), and a `mark` that is `manual` or one of `SourceID`'s raw values | 1.1 |
| `EventLog.insert(_: [ReadingDraft], in:)`, inside a transaction the caller has open, returning the readings with their `seq` and stamping the time zone of [records 1.7](../records/requirements.md#1.7) | Ingest steps 3 and 4 |
| `reading.seq` is usable as a foreign-key target with `ON DELETE CASCADE`, and every deletion is `RecordDeletion.delete`, a SQL delete in the same database | 7.4 |
| `EventLog.readings(kind:from:to:in:)` and `latestReading(kind:before:in:)`, both answered from an index at 1,000,000 readings | `GlucoseService` |
| `reading` may be observed with a `ValueObservation`, which fires on insert, edit and delete, once per bulk operation | 7.5, 10.2 |
| Glucose supplies its settings to the export as `ExportSetting` rows ([records design](../records/design.md), records 12.1); the export takes `glucose_reading` with the readings and omits `glucose_state` and `glucose_health_writer` | — |

### Tables (`GlucoseSchema`)

| Table | Columns | Notes |
| --- | --- | --- |
| `glucose_reading` | `reading_seq` primary key, references `reading(seq)`, cascade on delete; `health_sample_id` TEXT, unique where not null; `disputed` INTEGER default 0 | A row only for a `bgl` reading that came from Apple Health, or a reading that has been marked disputed, so the million sensor readings have none. |
| `glucose_state` | `id` = 1; `cgm_delivered_through` INTEGER (UTC ms) null; `exempt_next_delivery` INTEGER; `health_anchor` BLOB null | One row. `cgm_delivered_through` is the time of the latest deleted `cgm` reading (7.1); the rest describes the sources. |
| `glucose_health_writer` | `bundle_id` primary key; `name`; `provenance` | 4.5 |

In `SchemaCatalogue`, `glucose_reading` is `records`, and `glucose_state` and `glucose_health_writer` are `internal`.

### Other stores

| Store | Keys | Notes |
| --- | --- | --- |
| `UserDefaults.standard` | `glucose.settings` (`GlucoseSettings`); `glucose.source.<id>.*` (connected flag, last status); `glucose.sensor.peripheral` | Read by the app alone |
| App Group container, `glucose/` | `snapshot.json`, `widget-fetched.json`, `gate.json`, `gate.lock` | See above |
| `Credentials` | `libreLinkUpEmail`, `libreLinkUpPassword`, `libreLinkUpSession`, `sensorPairing` | `sensorPairing` holds one `SensorPairing`; what is inside it waits on the Libre 3+ work |

## Error Handling

| Condition | Behaviour | Criteria |
| --- | --- | --- |
| `ingest` throws | The transaction rolls back. The source reports `notWorking` and delivers the same readings again at its next read; no other source is told. | 3.5, 4.2 |
| A delivery fails validation | Nothing from it is stored; the source is `notWorking(.unrecognised)`. | 3.3 |
| Database not openable on a background launch | `Storage.init` throws; sources are not started until it is opened, at the first unlock. Apple Health keeps its anchor, LibreLinkUp returns its history at the next fetch, and the sensor's session asks from the last reading read. | 4.3, 6.5 |
| HealthKit inaccessible while locked | No state change; read again on unlock. | 4.3 |
| LibreLinkUp fetch fails | Stored readings kept; failure and last success shown; retried at the next opening. | 5.6 |
| LibreLinkUp rate signal, or two forced sign-ins in an hour | Gate interval becomes 900 s until the user reconnects. | 5.5 |
| LibreLinkUp rejects the email and password | Session deleted; no fetch; `signInRejected` until the user connects again. | 5.7 |
| Widget cannot read the session or the snapshot | It shows the entries it last built; with no snapshot at all, `—`. | 11.5, 11.3 |
| `gate.lock` cannot be opened | `claim` returns false; no request is made. | 5.4 |
| Sensor session throws | Nothing stored; `Cannot read sensor` with the failure. | 6.7 |
| Bluetooth off or denied | The sensor state says so; nothing else changes. | 6.6 |
| Snapshot write fails | Logged; the previous snapshot stands and is replaced at the next change. | 11.2 |

## Risks and Assumptions

- Risk: holding a `flock` in the shared container at the instant the app is suspended gets the app terminated | Verify: device check below | If wrong: `claim` runs inside a background-task assertion in the app; the widget extension is unaffected.
- Risk: the self-updating relative date text does not give the age format the visual page asks for | Verify: device check below | If wrong: `TimelinePlan` emits an entry every minute for 60 minutes and every 5 minutes after, and the age is formatted by `GlucoseDisplay`.
- Risk: the system grants the widget too few reloads for its own LibreLinkUp fetch to matter | Verify: count widget fetches over a day on the phone | If wrong: nothing changes in the design; the app's background fetch and the refresh control carry it.
- Assumption: the sensor announces a recognisable name and accepts a pending connection from a second app, as the Libre 3 evidence on the `archive/research` tag shows. The Libre 3+ is confirmed by the capture.
- Assumption: HealthKit's own conversion to mmol/L is used for Apple Health samples; 1.3's divisor applies where the source states mg/dL, which is LibreLinkUp.

## Testing Strategy

Package tests use Swift Testing and run on macOS with `swift test`.

| Area | Tests |
| --- | --- |
| `GlucoseRules.minute`, `mmol(fromMgPerDl:)` | Table tests at the half-minute boundary and at rounding boundaries. |
| `GlucoseRules.current` | One test per clause of 8.1: `bgl` inside and just outside the hold window, at each hold setting; a later `cgm` during a hold; a reading timed after the instant; none. Property: the result is never timed after the instant, and adding a point timed after the instant never changes it. |
| `GlucoseRules.trend` | Each threshold of 8.6 on both sides and both signs; fewer than two points; span under 10 minutes; `cgm` insufficient with `bgl` sufficient; provenances never mixed. Property: a constant offset added to every value leaves the trend unchanged. |
| `GlucoseIngestor` | Against a temporary database with Records' schema: first reading for a minute stored; second refused with the first unchanged; difference of 0.3 not disputed and 0.4 disputed; `bgl` never matched against `cgm`; Apple Health `bgl` once per sample; a reading that arrives after a later one stored; readings at or before the latest deletion dropped and not compared; exempt delivery stores older readings and clears the flag; a throw rolls back readings, anchor and exemption together; deleting a reading removes its row and lowers the disputed count. |
| Ingest properties | Seeded random deliveries from the three sources, interleaved with deletions: at most one `cgm` row per minute; no stored reading's value, time, provenance or source ever changes; ingesting the same delivery twice equals ingesting it once; after a deletion, no non-exempt LibreLinkUp or sensor delivery restores a reading at or before the latest deletion. |
| `GlucoseSnapshot.merged` | Fetched points after the latest deletion added; at or before it ignored; a minute already held keeps the snapshot's point. Property: for any snapshot and fetched set, `merged` equals what the ingestor stores from the same inputs. The `archive/research` tag's `GlucoseSnapshotMergeTests` is the evidence for the cases. |
| `TimelinePlan` | An entry at the hold window's end switching `bgl` to the later `cgm`; an entry where the trend becomes absent; no entries after 31 minutes except the chart's; the display at each entry equals `GlucoseRules` evaluated at that date. |
| `GlucoseDisplay` | No reading gives `—` alone; an old reading keeps value, provenance and status. |
| `LibreLinkUpClient` | Recorded responses through a stub transport: sign-in, redirect, each status, `connections` with 0, 1 and 2 people, `graph` mapping of time and value, one malformed entry failing the whole response, each row of the response table. |
| `RequestGate` | Two claims 299 s apart: second refused; 300 s: granted; slow mode after one rate signal and after two forced sign-ins within an hour but not after two 61 minutes apart; `reset` restores 300 s; a future `lastRequestAt` refuses; two processes claiming at once get one grant (a test helper executable). |
| `LibreLinkUpSource` | Connect stores nothing on any failure; a rejected re-sign-in deletes the session and stops fetching; `stop` keeps credentials and `disconnect` removes them; a failed fetch keeps `lastSuccessAt`. |
| `AppleHealthSource` | Against a fake `HealthStore`: first read asks for 90 days; anchor stored only with the readings; inaccessible error leaves anchor and state; new writer added as `cgm`; a changed writer applies to later samples only; reconnect clears the anchor. |
| `SensorState.derive` | One test per row of the order table, and each adjacent pair to fix the order. |
| `SensorSource` | Against a fake link and a fake decoder: readings ingested as they arrive; a throwing session stores nothing; `.ended` stops reconnection; `since:` is the last reading read; pairing replaces a pairing. |
| `GlucoseSources` | Only the selected one of LibreLinkUp and sensor is started; selecting sets the exemption; no failure changes the selection; one source's failure leaves the others' status unchanged. |
| `GlucoseService` | A stored, edited and deleted reading each produce a new snapshot and one reload call; a settings change does the same and changes no record. |

App tests run on the simulator with a Debug stub build.

| Area | Tests |
| --- | --- |
| Home (UI test) | With no reading, `—` and the grid only; with a reading, value, age, provenance and arrow; each grid button opens its mode; tapping the value selects Graph. |
| Glucose settings (UI test) | The sections of 12.1 and no others; the hold window and target range respect their bounds and steps; the disputed count follows a seeded database. |
| Widgets | Snapshot tests of each layout in full-colour, accented and vibrant modes, with and without a reading and a trend. |

Checked on the phone once the app is built:

- `accessoryCircular` and `accessoryRectangular` accept a `Button(intent:)` action while the phone is locked, and the widget redraws without the app opening (11.6).
- A tap on the refresh control shows a reading stored since the widget's last reload, with the day's reload allowance spent (11.6).
- The three small-layout buttons open the entry sheet and capture from a cold start and from the background, each emoji readable and each capsule taking the tap across its whole area (11.1).
- The age text advances each minute on the Lock Screen and in StandBy with the app not running, in the format of the visual page (11.4).
- A widget moves from a `bgl` reading to a later `cgm` reading at the hold window's end with the app not running (11.4).
- A widget fetches from LibreLinkUp after a restart and first unlock with the app not opened, and the app stores those readings at its next run (11.5, [platform 3.2](../platform/requirements.md#3.2)).
- The app and a widget claiming the gate together send one request (5.4); the app is not terminated for the lock when suspended.
- Apple Health samples written while the phone is locked are stored after unlock, none missing, by comparing counts with the Health app (4.3).
- Apple Health background delivery wakes the app when it is not running (4.2).
- The background refresh task runs and fetches with the app not opened for a day; the count of fetches is recorded (5.3).
- A paired sensor reconnects after going out of range and after the app is ended by the system, with no action (6.4).
- A sensor reading is in the database within 10 seconds of its time with the phone locked (6.3).
- An unfiltered Bluetooth scan finds the Libre 3+ by name in the foreground (6.1).
- A reading deleted in Records leaves Home at once and the widget at its next reload (7.5).

## Not yet designed

- 6.2, 6.3: the sensor's services, characteristics, session exchange, decryption and frame layout, which are the `SensorDecoder` conformer; waits on the developer's traffic capture of a Libre 3+ and on the written instruction and process for decrypting it. The work starts from what is on the `archive/research` tag, not from nothing: `specs/data/cgm-direct/`, `docs/agent-notes/libre3-direct-ble.md` and `docs/research/libre-rea.md`. Where those say on-device decryption is blocked, it is not.
- 6.1: whether pairing needs a step beyond the Bluetooth search (activation or a scan of the sensor), and what `sensorPairing` holds; waits on the capture.
- 6.1: the announced name the search matches for a Libre 3+; waits on the capture.
- 1.1 for the sensor: how the sensor's own clock maps to the time a reading was taken; waits on the capture.
- 6.5: how the sensor's held readings are requested and how far back they go; waits on the capture.
- 6.7: which read failures can be told apart, and so the reasons shown with `Cannot read sensor`; waits on the capture.
- 6.8: how the sensor signals the end of its life; waits on the capture.
- 6.10: whether the vendor's app keeps receiving once Medata is paired; waits on the capture and a device check with both apps installed.
- 6.3: that decode and ingest fit the Bluetooth background wake on the reference device; waits on the decoder.
- 6.7: the failure copy for each sensor read failure beyond the two in [visual/pages/glucose-settings.md](../platform/visual/pages/glucose-settings.md); waits on the capture.
