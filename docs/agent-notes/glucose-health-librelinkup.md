# Glucose: Apple Health and LibreLinkUp

Two of the three sources of glucose readings: Apple Health, read on the phone, and LibreLinkUp, Abbott's web service for followers of a Libre sensor, asked at most once every five minutes. The app and its widgets share that allowance through the *request gate*, a small locked file. Package sources: `Sources/LibreLinkUp/` (`LibreLinkUpClient`, `LibreLinkUpSession`, `RequestGate`, `LibreLinkUpFetcher`, `WidgetFetchedStore`), `Sources/Glucose/` (`HealthStore`, `AppleHealthSource`, `LibreLinkUpSource`), `Sources/GateClaimHelper/`; tests in `Tests/LibreLinkUpTests/` and `Tests/GlucoseTests/`. The app's part is `Medata/App/GlucoseRefresh.swift`. The rules are [glucose 4](../../specs/glucose/requirements.md#4-apple-health) and [5](../../specs/glucose/requirements.md#5-librelinkup).

Three terms used below: the *exemption* lets the first delivery after a change of connection store readings older than the latest deletion ([glucose 7.2](../../specs/glucose/requirements.md#7.2)); the *latest deletion* is the time of the latest `cgm` reading the user deleted, and deliveries at or before it are dropped, so a deleted reading does not come back; `epoch` is a counter raised at each connect or disconnect, so that a result asked for earlier is dropped. The third source is in [glucose-sensor.md](glucose-sensor.md), and storing in [glucose-rules-ingestion.md](glucose-rules-ingestion.md).

Numbers such as 5.4 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/glucose/decision_log.md).

## LibreLinkUp client

- The API is the one on the `archive/research` tag (`git show archive/research:docs/agent-notes/librelinkup-api.md`). Every test uses a stub transport with responses in that note's form; no check against the real service is recorded.
- `LibreLinkUpTransport` is the seam; `URLSession` conforms. `LibreLinkUpClient()` uses an ephemeral session with a 15 second request and resource timeout, and each request also carries a 15 second timeout.
- Headers set: `product` (`llu.ios`), `version` (`4.16.0`), and when signed in `Authorization` and `account-id`. The sign-in also sets `Content-Type`, which describes the JSON body it posts. No `User-Agent` is set, so the system's goes out, where the `research` client sent a browser's. Whether the service accepts requests without it is not known.
- Sign-in: status 0 with `redirect` repeats once at `api-<region>.libreview.io`; the region must be ASCII letters and digits only, since it becomes part of the host the email and password are sent to. Status 2, or HTTP 401, is `signInRejected`; status 4 is `accountStepPending`; any other status is `unrecognised`.
- Response order in `send`: a transport error is `unreachable`; 429, 430 or a body with `error code: 1015` or `error 1015` (any status) is `tooFrequent`; 401 is what the caller says (`forcedSignIn` for `graph`, `signInRejected` for sign-in, `unrecognised` for `connections`); 403 with status 920 is `updateRequired`; anything but 200 with a body that decodes is `unrecognised`.
- `data` is decoded only when `status` is 0, and is then required.
- `graph` returns the history first, then the latest measurement. `glucoseMeasurement` may be null or absent; `graphData` is required. A `DateFormatter` is made for each response, since it is not `Sendable`.
- `LibreLinkUpError.forcedSignIn` has no `SourceFailure` of its own: `LibreLinkUpSource.failure` maps it to `signInRejected`, and the source handles it before that mapping is reached.
- `LibreLinkUpSession.read` throws `credentialsUnavailable` both when the store throws and when what is stored does not decode.

## Request gate

- `gate.json` holds `lastRequestAt`, `interval`, `forcedSignIns` and `signInNeeded`. Every call, `nextOpening` included, runs under an exclusive `flock` on `gate.lock`, and writes only if the state changed.
- `recordForcedSignIn` sets `signInNeeded`; `recordSignedIn` and `reset` clear it. While it is set (`needsSignIn`) the fetcher sends nothing and claims no slot, for the app and the widgets alike: the refused session would be refused again, and one expiry would count as two forced sign-ins and start slow mode (5.5). This is how a widget stops after a 401 (Q27).
- `reset` restores the 300 second interval and clears the forced sign-ins. It keeps `lastRequestAt`, so disconnecting and reconnecting does not allow a second readings request inside 5 minutes (5.4).
- A `lastRequestAt` after `now` refuses, and `nextOpening` is then that time plus the interval. Nothing clears it: if the clock was ahead when a slot was claimed and is then set back, no request is sent until the clock passes it.
- When the lock cannot be opened or the state cannot be stored, `claim` is false and `nextOpening` is one interval from `now`.
- The gate makes its directory if it is missing.
- `GateClaimHelper` is an executable target with no product; `LibreLinkUpTests` depends on it so `swift test` builds it. The test finds it beside the test bundle through `Bundle(for:)` on a class in the test target (`Bundle.allBundles` does not list the bundle under Swift Testing). Both processes sleep until one agreed moment before claiming; with the `flock` taken out, the test fails in most rounds.

## Fetcher and the widget-fetched file

- `fetch(_:)` reads the session before it claims the gate (Q26). A slot is then spent only when a request follows; otherwise a widget with no account connected would spend slots and delay the first fetch after connecting. `fetch(_:)` returns nil when nothing was sent: no session, the gate refused, or a sign-in is needed. Its argument is what made the call, which is only logged ([glucose-logging.md](glucose-logging.md)).
- `WidgetFetchedStore.write(_:after:)` keeps the points already in the file with the new ones, one per stored millisecond with the new one winning, and leaves out everything at or before the latest deletion given, and what is over 12 hours older than its latest point. The app never rewrites the file; it removes it only on disconnect.

## Apple Health source

- `HealthStore` has four calls: `requestReadAuthorisation`, `setBackgroundDelivery(_:)` (enable and disable are one call), `observe()` and `read(anchor:since:)`. It carries no HealthKit type: an anchor is `Data`, a sample is `HealthSample`. `HealthKitStore` is in the same file inside `#if os(iOS)`; `swift test` never compiles it and nothing tests it; `make debug` compiles it.
- `HKObserverQuery`'s completion handler is not declared `Sendable` in the iOS 27 SDK; it is held `nonisolated(unsafe)` and wrapped.
- A first read is any read with no stored anchor: `since` is 90 days before now. `connect` and `disconnect` clear the anchor through `GlucoseIngestor.clearHealthAnchor`.
- `start()` makes the observer query before it awaits background delivery, so two starts at once (launch and the scene becoming active) run one query.
- Reads are chained: each waits for the one before, so two triggers at once do not both read from the same anchor.
- A read that returns after a disconnect or a new connection stores nothing (`epoch`).
- `noReadingsReceived` ends when a read returns a sample, whether or not it was stored: a sample refused as already held counts as delivered. `lastReadingAt` is the latest sample start seen. `disconnect` clears both.
- A failed authorisation request leaves the source not connected and shows `notWorking(.healthUnavailable)`; the failure is shown ahead of `notConnected`.
- Whatever stops a delivery being stored, a database error included, is shown as `unrecognised`.
- `protectedDataBecameAvailable()` is a method the app calls; the source observes no notification itself. `MedataApp` calls it on `UIApplication.protectedDataDidBecomeAvailableNotification`.

## LibreLinkUp source

- The service answers with its history of about 12 hours and the latest reading. What the sensor held while the phone was out of its reach is in a later answer, behind newer readings, so all of each answer is compared with what is stored (glucose 7.1). What is older than the history when Medata next fetches is lost.
- `connect(email:password:)` returns nil or the `SourceFailure`. It stores the three credentials and sets the exemption only after sign-in and `connections` both succeed; if storing fails, what was stored is deleted and the failure is `credentialsUnavailable`. A failed connect leaves an earlier connection untouched.
- `connect` makes no readings request itself, then starts the schedule, which fetches at once when the gate is open.
- `start()`, `backgroundRefresh()` and every cycle do nothing unless the source is connected, LibreLinkUp is the selected `cgm` connection, and the failure is not `signInRejected`. The selection is read from `GlucoseSettings(defaults:)` each time, so whoever changes it saves the setting first.
- One cycle is: drain the widget-fetched file, sign in again if the gate says a sign-in is needed, fetch, ask the scheduler for the background task at the gate's next opening. The schedule task runs a cycle, sleeps until the next opening, and repeats. When the gate did not move (the session could not be read), it sleeps one interval. A `start()` while the schedule is asleep runs one cycle itself; the gate keeps the two from both requesting.
- Cycles run one at a time: each waits for the one before (`cycling`), as Apple Health's reads do. A cycle whose caller is cancelled (the schedule stopped, the background task out of time) cancels itself and the cycle it waits for, and with them any request in flight. So the background task's refresh ends after a fetch the schedule has in flight, not while it runs: on a launch for the task the schedule starts too, and either may claim the gate.
- After a 401 the source signs in again at the stored session's host with the stored email and password and keeps the patient identifier. If that succeeds the state stays as it was and `recordSignedIn` is called. If it fails another way (network, rate) the old session stays and the failure is the state; the next cycle signs in again before it fetches, and sends no readings request until that works. The same start-of-cycle sign-in is what answers a 401 a widget received. After such a sign-in the cycle fetches at once if the gate is open; a 401 the app's own fetch received leaves the gate closed, so its readings wait for the next opening.
- A rejected sign-in again deletes the session only; the email and password stay until the user connects again or disconnects. The failure is restored from the stored status at the next launch, which is what keeps a relaunch from fetching.
- A fetch whose readings cannot be stored is `unrecognised` and does not move `lastSuccessAt`.
- A fetch that returns after `stop()` or `disconnect()` is dropped (`epoch`).
- The drain delivers only the points the app does not hold and would store (`GlucoseIngestor.missing(from:)`, Q25). The app never removes the file, so the others were delivered at an earlier drain; delivered again they would store nothing and spend the exemption a change of connection set. A drain with nothing after that time ingests nothing and writes no `widget_drain` line.
- A drained delivery moves `lastReadingAt` and not `lastSuccessAt`. A drain with new points is an ordinary `libreLinkUp` delivery, so it spends the exemption a connection set.
- `sleep` and `now` are injected. The tests use the real gate in a temporary directory, a clock they move and a sleep they wake.

## App

- `MedataApp.init` calls `GlucoseRefresh.register` on every launch, before launch ends, whether or not `Storage` opened: a launch for a pending task must find its handler. The handler runs `GlucoseSources.refreshInBackground()`, and does nothing when the database still cannot be opened ([glucose-sources.md](glucose-sources.md)).
- `GlucoseRefresh` submits with `submitTaskRequest(_:completionHandler:)`; `submit(_:)` is deprecated in iOS 27. The simulator refuses the request, which is logged as `refresh_not_scheduled`.
- When the task expires, the work task is cancelled; the request in flight, the schedule's included when the task's cycle is waiting for it, then fails as `unreachable` and the task is completed.

## Tests

- `Tests/GlucoseTests/TestSupport.swift` holds `eventually`, `settle`, `MemoryCredentials` and `TestClock` for every glucose test. `LibreLinkUpTests/Support.swift` has its own, since test targets share no code.
- To make `ingest` throw and then succeed, the Apple Health tests add and drop a trigger that aborts inserts into `reading`.
