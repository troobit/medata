# Integrations (INT)

Every external system Medata exchanges data with: Apple Health, the Libre cloud follower, Libre screenshots and the Libre sensor, the photo library, local notifications, remote model providers, and medreg. Each section is the contract with one external system; what is stored is `data.md`, and whether data may travel is PLT-2. The frameworks used are listed in PLT-8.

## 1. Principles

- **INT-1.1** Every glucose source SHALL sit behind one source interface reporting a stable source id, a connection state, and readings as (UTC instant, value, unit) pairs, all feeding one ingestion path that applies DATA-8. Several sources MAY be connected at once; with none, the system reports not-connected and changes nothing.
- **INT-1.2** Vendor network calls SHALL be made only from the ingestion module, which no estimation module depends on (PLT-7).
- **INT-1.3** WHERE an integration relies on undocumented vendor behaviour (the LibreLinkUp API, Bluetooth characteristics, screenshot layouts), the system SHALL detect breakage and degrade to a truthful not-connected or rejected state with the reason, never to stale data shown as fresh. Its constants SHALL be updatable in one place.
- **INT-1.4** Prefer an official channel over an unofficial one whenever both supply the same data.
- **INT-1.5** A revoked permission or disconnected source SHALL present as not-connected, never as an empty success; disconnecting clears the source's credentials and keeps its readings.

## 2. Apple Health: glucose

- **INT-2.1** WHEN the user connects Apple Health, the system SHALL request blood-glucose read access through the system sheet; if refused, the source records nothing.
- **INT-2.2** On connection the system SHALL backfill the prior 90 days, skipping stored readings; reconnecting re-runs the backfill.
- **INT-2.3** The system SHALL ingest everything added since the last committed ingest — through HealthKit background delivery, and on every app open — advancing its anchor only after the write commits.
- **INT-2.4** Settings SHALL list every writer that has contributed glucose and let the user classify each as `blood meter` or `sensor` (default `sensor`), effective for later samples. Writer identifiers SHALL NOT be hard-coded.
- **INT-2.5** Apple Health access makes no network call.

## 3. Apple Health: workouts

- **INT-3.1** WHEN the user connects workouts in Settings › Insulin, the system SHALL request workout read access and, while connected, import completed workouts from the previous seven days on launch and on every foreground, without a background-delivery promise.
- **INT-3.2** Each workout SHALL become an `activity` event with the store's UUID as id, duration in minutes, provenance `healthkit`, and the source app in the note; existing ids are skipped. Swimming, cycling, running, walking and strength map to existing kinds; other types map to `other`.
- **INT-3.3** Read access is opaque: zero workouts may mean none exist or access was declined; the state SHALL say so rather than claim either. Disconnecting stops imports and keeps recorded workouts. No activity coefficient is ever assigned automatically.

## 4. LibreLinkUp follower

An unofficial cloud API; there is no Medata backend. The client is adapted from xDrip4iOS's LibreLinkUp follower (PLT-16).

- **INT-4.1** The system SHALL authenticate from the device with credentials in secure storage (PLT-3), handling region redirect and the account-id header.
- **INT-4.2** Values arrive in mg/dL and are converted per DATA-8.5. There is no stable per-reading id; identity is (patient id, factory timestamp).
- **INT-4.3** The system SHALL fetch every **5 minutes** while foregrounded, schedule best-effort background refresh, and catch up on open. The interval SHALL never be shorter than 5 minutes (the vendor bans accounts polling at about 3).
- **INT-4.4** The app and its widget SHALL share one budget of one request per 5 minutes: each records a request in the shared container **before** sending, and neither sends while the last request is younger than the interval. The gate is advisory. A user-initiated connect MAY spend one validation request through a closed gate; OS-initiated background work SHALL NOT. A widget fetch updates only the display snapshot.
- **INT-4.5** WHEN rate-limit or ban signals appear (HTTP 429, vendor status 920, forced re-login churn), the baseline SHALL roll back to 15 minutes, with dormant adaptive tightening (5 minutes while the newest reading is below 5.0 mmol/L or falling ≥ 0.111 mmol/L per minute) retained for that purpose.
- **INT-4.6** A failed fetch SHALL surface the failure and the last successful fetch time in Settings, keep all readings, and retry on schedule.

## 5. Libre screenshot import

- **INT-5.1** The user SHALL be able to pick one or more Libre screenshots (8-hour home view or 24-hour daily report); each is processed independently on-device, with progress and a per-image summary (stored, skipped, rejected with reason, warnings, overlaps within and beyond ±0.3 mmol/L).
- **INT-5.2** Extraction SHALL be a faithful port of the reference `imgdatacollector` pipeline (text recognition → view classification → axis calibration → trace extraction → 5-minute sampling); deviations are recorded as decisions.
- **INT-5.3** Dates: a daily report takes its printed date; an 8-hour view takes the photo's creation date (else EXIF) in the device time zone, readings before a midnight crossing going to the previous day. An unidentifiable view, uncalibratable axis or unknown date rejects the image; a contradicting weekday or an asset date earlier than the printed date warns. Days with a DST change warn.
- **INT-5.4** Values are read at 5-minute marks (≤ 288 per day) at the vertical centre of the trace stroke (local extremum at turning points), unclamped, excluding gridlines, target band and the current-reading marker. Gaps over 10 minutes stay empty; shorter gaps interpolate linearly.
- **INT-5.5** Each image's rows and processed marker commit in one transaction; an identical image already processed is skipped.
- **INT-5.6** The bundled 9-image ground-truth corpus SHALL gate the port in the test suite: per image ≥ 95 % within ±0.3 mmol/L, none beyond ±0.6, ≥ 98 % of truth marks yielding a reading, none where truth marks the trace absent.
- **INT-5.7** The importer was built against LibreLink screens; screens from the new Libre app SHALL be added to the ground-truth corpus before they are accepted.

## 6. Libre sensor over Bluetooth

A second Bluetooth central connected to the worn Libre 3/3+ gives a reliable background wake aligned to each new reading. It carries no glucose value.

- **INT-6.1** The heartbeat SHALL be a wake source, distinct from reading sources: it writes nothing and only invokes the LibreLinkUp fetch, under INT-4.4, about 1 s after each debounced heartbeat (≥ 30 s apart), only while LibreLinkUp is connected.
- **INT-6.2** Pairing SHALL be a foreground action (scan for names beginning `ABBOTT`, user confirms, persist the peripheral identifier); later connections use the identifier without scanning; a replaced sensor shows a re-pair state.
- **INT-6.3** The central SHALL coexist with the vendor app's session, never pair or hold the sensor's PIN, use only the Bluetooth background capability the platform allows, and restore state so an OS relaunch re-attaches the wake.
- **INT-6.4** The heartbeat is off by default (developer switch), with states: Bluetooth off or denied, re-pair needed, scanning, connected, stale (> ~70 s without a beat); the last-beat time persists.
- **INT-6.5** Nothing SHALL claim per-minute cloud freshness: the gain is a bounded worst-case staleness of about one budget interval plus one beat (~6 minutes).
- **INT-6.7** The vendor uploader app is a user-controlled prerequisite. A regional store restriction is a documented, recoverable step (switch store region to the sensor's country of purchase), never a terminal block; without an uploader, states degrade truthfully.

## 8. Photo library

- **INT-8.1** A nadir photo taken with Medata's camera SHALL be saved to the photo library after a successful estimate, with add-only access requested at first capture, and referenced by its asset id. If access is refused, the meal is saved with an empty photo id and surfaces show a placeholder.
- **INT-8.2** Deleting a meal SHALL NOT delete the photo.
- **INT-8.3** Past photos SHALL be picked through the system photo picker, which needs no library permission (UI-3.12). A picked photo is not saved again; the meal references it by the asset identifier the picker returns.

## 9. Local notifications

- **INT-9.1** WHEN a scheduled dose becomes due (DATA-14), the system SHALL deliver a local notification naming kind and nominal amount, repeating at a configurable interval while outstanding and stopping on logging, closing, or after a configurable number of follow-ups.
- **INT-9.2** Notifications SHALL be dated one-shot requests on a rolling horizon within the pending-notification limit, min(7, 64 ÷ (enabled schedules × (follow-ups + 1))) days, rebuilt on every foreground, schedule change and occurrence close. No push, no server, no critical or time-sensitive interruption level, no medical-alert presentation.
- **INT-9.3** The notification SHALL offer `Log` (records the nominal dose **without opening the app**) and `Adjust` (opens the dose sheet seeded with it).
- **INT-9.4** Permission SHALL be requested only when a schedule is first enabled; if refused or revoked, the in-app card and one-tap `Log` keep working and nothing re-prompts.
- **INT-9.5** The reminder machinery SHALL be a general local-reminder capability, reusable for a delayed follow-up dose (DATA-15.3).

## 10. Remote model providers

Remote estimation (EST-19) calls the provider directly from the phone on the user's own account; there is no Medata backend.

- **INT-10.1** Providers SHALL come from one bundled list, starting with Anthropic and OpenAI models. Each entry pins: provider and endpoint; the exact model id (never a "latest" alias); the model's display name and tag (UI-14.8); the template it was scored with (TRN-5.6); and a timeout (default 5 s).
- **INT-10.2** The user SHALL paste their own API key for each provider they use. It is stored per PLT-3.1 and never logged, exported or recorded.
- **INT-10.3** Each request SHALL use the provider's own API with image input and a JSON-schema response, through one thin client with one small request builder per provider (PLT-16). A response that fails the schema is recorded as `invalid` and applied to nothing. There is no automatic retry.
- **INT-10.4** Calls SHALL NOT be limited by count or cost. A failed call shows the baseline (EST-19.6). An authentication or payment error is shown in Settings until a call succeeds.
- **INT-10.5** A different model SHALL be a new entry, with its own tag and its own TRN-5.6 score; recorded answers keep the tag they were made under. WHEN a pinned model is retired, its entry SHALL become unavailable; the system SHALL NOT substitute another model.
- **INT-10.6** Provider clients SHALL live in their own module, absent from the offline path (EST-19.10). Mac reference adapters are TRN-11.3.

## 11. medreg

- **INT-11.1** The only interface with medreg SHALL be the export archive (DATA-11) and the insulin-event convention (DATA-7.1); its contract is DATA-16. Shared fixtures keep IOB and the loader in parity (PLT-14.4).

## Decisions

| Date | Decision |
|---|---|
| 2026-12-03 user | Remote estimation uses the user's own API key, pasted in Settings, starting with Anthropic and OpenAI. Calls are not limited by cost; the user always sees which model is selected. The simplest client wins. |
| 2026-12-03 user | The LibreLinkUp client is adapted from xDrip4iOS's follower (GPL-3.0): the least new code and the fastest release. Licence is not a selection criterion. |
| 2026-12-03 | No caching, call-gating or cost display is built: at three meals a day, even Sonnet 5.5 or GPT-6.2 Sol costs under $1 a month in API calls (2026-12-03 prices). |

## Open

| ID | Item | Closes when |
|---|---|---|
| INT-O2 | Device checks: Health backfill on real data; ~5-minute follower cadence with rollback; widget drops not-newer snapshots; heartbeat ~1/min alongside the vendor app; out of range goes stale then reconnects | Seen on the reference device |
| INT-O4 | First provider entries: Anthropic and OpenAI models scored on the corpus (`docs/agent-notes/remote-estimation.md`) | Entries pass TRN-5.6 and are bundled |
