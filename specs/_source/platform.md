# Platform (PLT)

The foundations every domain stands on: storage, privacy and security, permissions, retention, licences, module boundaries, the iPhone services used, build configurations, provenance, verification and the development process. Privacy rules here override any domain requirement that would move data further.

## 1. Storage

- **PLT-1.1** The database SHALL be one SQLite file plus an immutable per-meal artefact directory; image, depth and mask bytes SHALL NOT be stored as blobs. No framework owns the schema (no Core Data or SwiftData): it is plain SQL, so the exported file reads directly in medreg (DATA-16.4).
- **PLT-1.2** Schema changes SHALL be additive (`CREATE TABLE IF NOT EXISTS`; version-gated `ALTER` only where unavoidable) and bump `schema_version`. The authoritative history is the migration code.
- **PLT-1.3** Pre-release no migration is owed for reshapes; from the first release every schema change SHALL ship with a migration that preserves data.

## 2. Privacy

- **PLT-2.1** All records, artefacts, outcomes, correction records and settings SHALL be stored only on the user's device, in the app's private storage and the container it shares with its own widget. There SHALL be no Medata account, backend, cloud sync, analytics or telemetry.
- **PLT-2.2** The only paths by which data leaves or enters the device are below; adding one requires a decision row and an update here.

| Path | Direction | Data | Condition |
|---|---|---|---|
| Health store | in | glucose samples, workouts | user grants access (INT-2, INT-3) |
| LibreLinkUp | out / in | credentials; readings | user connects (INT-4) |
| Libre sensor (Bluetooth) | in | connection events only | developer switch (INT-6) |
| Photo library | out | nadir photo | add-only access (INT-8) |
| Remote estimation | out / in | meal photo with numbered outlines and volumes; estimates | Settings switch (PLT-2.4) |
| Export archive | out | the user's records and artefacts | user action (DATA-11) |
| Wired developer pull | out | bundles, notes, screenshots, database | field builds only (TRN-10) |
| Speech language asset | in | on-device speech model | first field-build use |

- **PLT-2.3** The on-device estimation path SHALL make no network call; vendor calls are made only from the ingestion module.
- **PLT-2.4** Remote estimation SHALL be one switch in Settings, off by default (UI-12.5). Requests SHALL carry only what EST-19.2 lists: no glucose, insulin, identity, location, image metadata or device identifiers. Turning it off stops calls immediately; recorded answers keep their tag.
- **PLT-2.5** About's processing line SHALL say all processing is on-device; WHEN remote estimation is on, it SHALL instead say meal photos are sent to the named provider and model when estimating.
- **PLT-2.6** The export SHALL contain only the user's records and artefacts, reference photos by id rather than embed them, and contain no device identifiers, network addresses, account data or telemetry. It is user-initiated; the app sends it nowhere itself.
- **PLT-2.7** Capture bundles, notes and screenshots contain imagery of the user's surroundings; they SHALL exist only in field builds and be compiled out of product builds.

## 3. Credentials

- **PLT-3.1** Vendor and model-provider credentials SHALL live only in platform secure storage, readable after first unlock so background refresh works, shared with the app's widget; they SHALL never appear in records, logs, exports, notes or research records.
- **PLT-3.2** The widget SHALL render from its snapshot when credentials are unreadable.
- **PLT-3.3** Development-tool provider credentials SHALL stay in the developer's Mac environment, never in an app or repository.

## 4. Permissions

- **PLT-4.1** Each permission SHALL be requested at first use of its feature — camera and motion at first capture, photo add-only at first save, health store at connect, Bluetooth at enabling the heartbeat, notifications at enabling a schedule, speech at the first spoken note — never at launch, with functional usage strings.
- **PLT-4.2** A denied permission SHALL degrade only its feature, with a functional state and a route to system settings; nothing re-prompts. System prompts are platform copy, not app disclaimers.

## 5. Retention and deletion

- **PLT-5.1** Every record type SHALL be deletable individually, in bulk, by date range and all at once (DATA-10); deleting a meal removes its artefacts but never the photo.
- **PLT-5.2** An artefact retention scheduler (30 / 90 / 365 days / indefinite) stays deferred behind a flag; until enabled, artefacts live until their meal is deleted. Any age-based sweep SHALL exempt meals with correction records.

## 6. Licences

- **PLT-6.1** About SHALL attribute every data source whose licence requires it: CoFID (Food Standards Agency, Crown Copyright, OGL v3), AFCD (FSANZ, CC BY 4.0), Nutrition5k (Google Research, CC BY 4.0, "values adapted: portion-volume calibration factors are derived from the dataset"), Food Recognition Benchmark 2022 / MyFoodRepo (CC BY 4.0), and MetaFood3D (CC BY-NC 4.0) while any shipped artefact derives from it.
- **PLT-6.2** Licence provenance SHALL be recorded for every dataset, calibration bake and model build, and the strictest contributing licence stamped into the shipped artefact (database metadata; model metadata).

## 7. Module boundaries

- **PLT-7.1** Estimation modules (capture, segmenter, geometry, foods) SHALL make no network call and SHALL NOT depend on glucose, dosing or remote-estimation modules. Remote-estimation clients live in their own module; the offline path builds and tests without it.
- **PLT-7.2** The dose calculator SHALL have no dependencies; persistence does not depend on it. Vendor networking lives only in the ingestion module. The widget-shared module depends only on the standard library; widget framework types appear only in the widget.
- **PLT-7.3** The harness SHALL call device implementations, never copies.
- **PLT-7.4** Deliberate duplication is allowed only where sharing would couple unrelated change rates, and is recorded (UI-13.1).
- **PLT-7.5** Each persisted key and shared constant SHALL be declared once and read by every consumer; round-trip tests use the production reader.
- **PLT-7.6** The app and widget SHALL share a container and a credential group (App Group `group.rtob.MeData`, keychain group `$(AppIdentifierPrefix)rtob.MeData.shared`). Because a mis-provisioned group fails silently, both are verified by a round-trip and by reading the signed entitlements after each provisioning change.
- **PLT-7.7** Background modes and Bluetooth and notification capabilities SHALL be declared only when the feature that needs them ships.

## 8. iPhone services

Requirements state behaviour; this table records which framework supplies each capability.

| Capability | Framework | Used by |
|---|---|---|
| AR session, depth | ARKit; LiDAR scene depth | EST-2; iPhones without LiDAR use 2-view + card (PRD-3.3) |
| Segmenter runtime | Core ML, Neural Engine | EST-3, TRN-4 |
| Card detection | Vision rectangles | EST-2.7 |
| Photo picking | PhotosUI system picker | UI-3.12, INT-8.3 |
| Frame conversion | vImage | EST-2.3 |
| Text recognition (screenshots) | Vision | INT-5 |
| Health store | HealthKit | INT-2, INT-3 |
| Credentials | Keychain, shared access group | PLT-3, PLT-7.6 |
| App–widget sharing | App Group | PLT-7.6 |
| Widgets | WidgetKit: Lock Screen, Home Screen, StandBy | UI-11.2 |
| Launchers | App Intents; WidgetKit controls; app-icon quick actions | UI-11.1 |
| Notifications | Local notifications with actions | INT-9 |
| Background refresh | Background app refresh tasks; HealthKit background delivery | INT-2.3, INT-4.3 |
| Bluetooth | CoreBluetooth with state restoration | INT-6 |
| Photos | Photo library, add-only | INT-8 |
| Speech (field builds) | On-device speech recognition | TRN-9.1 |
| Device pull (field builds) | `devicectl` | TRN-10 |

## 9. Toolchain

- **PLT-9.1** The latest Xcode and iOS SDK at each build, deploying to the latest iOS release (PRD-3.1); Swift 6 with strict concurrency and `MainActor` default isolation; shared code in local Swift packages; new files picked up by synchronised groups; derived data per checkout so worktrees never share build products.
- **PLT-9.2** Every configuration SHALL build with zero warnings; deprecated APIs are replaced, not suppressed.

## 10. Build configurations and profiles

| Configuration | Segmenter | Profile | Purpose |
|---|---|---|---|
| Debug | stub only | field | UI and logic work; deterministic estimates |
| Release | model or stub | field | The developer's daily build; field loop on |
| ProductRelease | model | product | The build without field machinery |

- **PLT-10.1** The field profile SHALL include the note affordance, bundle recording, developer switches, `Weighed mass` and the Developer settings. The product profile SHALL compile them out behind one compile-time flag, kept as simple as possible, with one build check that the product binary contains none of them.
- **PLT-10.2** Profile, configuration and segmenter SHALL be selected at compile time; no runtime toggle can switch a product build into field behaviour.
- **PLT-10.3** The harness SHALL compile only into its own target (`HarnessCLI`, `HARNESS_ENABLED`); the stub only into debug or explicit stub builds.

## 11. Commands

- **PLT-11.1** One `make` interface SHALL cover daily work, with axes `CONFIG=Debug|Release|ProductRelease` × `SEGMENTER=model|stub` and shortcuts `make debug`, `make dev`, `make dev-stub`, `make product`; `make app` builds without a device; `make deploy` builds, installs and launches, retrying the known transient install failure and echoing the deployed stamp.
- **PLT-11.2** `CONFIG=Debug SEGMENTER=model` SHALL be refused; `SEGMENTER=model` refuses without a bundled model and prints its version; a stub build restores any manifest it edits, on success or failure.
- **PLT-11.3** Other targets: `make model`, `make food-db`, `make test`, `make test-python`, `make spell`, `make logs`, and the field targets (TRN-15.2). `make help` is generated from `##` comments; prose lives in `docs/`.

## 12. Build provenance

- **PLT-12.1** Every build SHALL carry a stamp `<git short sha>[-dirty]-<YYYYMMDD-HHMMSS>`, computed in one place, embedded in the app, logged at every launch with segmenter source and profile, and written on every correction and outcome record.
- **PLT-12.2** Dirtiness considers tracked files only; a stub build's own manifest edit does not mark it dirty.
- **PLT-12.3** Before any device result is trusted, the launched stamp SHALL be matched to the deployed stamp.

## 13. Diagnostics

- **PLT-13.1** Each shutter tap SHALL log one trail at info level in all builds: `fired` / `blocked`, capture start/end, estimate start/end (meal id and path, or failure and coverage), and `pipeline.stage.end name=<stage> latencyMs=<n>`. Every launch logs `event=launch buildStamp=… segmenterSource=… profile=…`.
- **PLT-13.2** High-frequency diagnostics (per frame, per live inference) SHALL log at debug level only, so they cannot evict the events that explain a failure.

## 14. Verification

- **PLT-14.1** A change is complete only when the test suite passes (XCTest and Swift Testing totals both reported), the spelling check passes, the build has no warnings, and every acceptance criterion it touches is verified — on the reference device where the criterion is physical or visual.
- **PLT-14.2** CI SHOULD build every configuration on every change (PLT-O2).
- **PLT-14.3** A check SHOULD reject inline system colours in views (PLT-O3).
- **PLT-14.4** Tests SHALL use deterministic inputs (fixed seeds, the stub, committed slices) and assert measured behaviour wherever a committed fixture exists. Cross-repository parity stays executable: IOB and the export loader against medreg, and harness replay against the device.
- **PLT-14.5** A task needing a device, a purchase, a physical sitting or a human judgement is a STOP task: agents stop there rather than simulate it; a ledger with only STOP tasks left reports "nothing to do".

## 15. Process

- **PLT-15.1** These requirements are the source of truth; a disagreement between code and requirement is a defect reconciled one way or the other and recorded.
- **PLT-15.2** Work SHALL proceed: requirements (this set, EARS, numbered) → specification and design (grounded in measured evidence or cited literature) → tasks (a `rune` ledger) → implementation → review, with approval gates even when working alone, each offering an "explain it first" option. Specifications and task ledgers are built with `/starwave-tasks` and `/rune-tasks`.
- **PLT-15.3** Modes: **full** for estimation maths, data model, refusal and safety paths, public contracts; **small** (< ~80 lines, 1–3 files, one domain, no privacy, performance or safety effect); **iterative** for taste- or target-driven work (UI look, copy, β tuning): observe real output, get an independent reading, stop at the bar and record it.
- **PLT-15.4** A decision SHALL be recorded as a row in the owning domain's *Decisions* table (date, decision) in the same change that amends the requirements it governs. Changing a decision rewrites its row; superseded positions are not kept.
- **PLT-15.5** Every task SHALL be committed when done (one commit per task); ledgers are resumable; parallel-agent run state is disposable.
- **PLT-15.6** Where work is parallel or a choice risky, two or more variants MAY be built and compared by a report naming verified bugs; one is adopted, the others' improvements folded in, the rest retired.
- **PLT-15.7** Agents SHALL NOT have git write access in automated loops with a designated committer, and SHALL NOT bypass a guard to make progress.
- **PLT-15.8** Names SHALL describe capabilities, never layers (screen, tab, view), efforts or phases (cleanup, v2) or "feature".
- **PLT-15.9** Code SHALL build on existing work: Apple frameworks first, then maintained open-source packages or code, whatever their licence. Choose whatever reaches a working release soonest with the least new code. Code SHALL be written in-house only where that is demonstrably faster and simpler, with the reason recorded in PLT-16.

## 16. Dependencies

What each capability is built on (PLT-15.9). A row changes in the same change as the code that adopts it.

| Need | Built on | Why in-house, where it is |
|---|---|---|
| UI components | Apple's UI Kit for the targeted iOS (iOS 27); SwiftUI (UI-14.9) | |
| Charts | Swift Charts | |
| Database access | GRDB.swift: SQL-first access, migrations, change observation | |
| Segmenter runtime and export | Core ML; coremltools; torchvision DeepLabV3 + MobileNetV3-Large | |
| Frame conversion, linear algebra | vImage; Accelerate (LAPACK) | |
| Picking past photos | PhotosUI `PhotosPicker` | |
| Card pose (PnP) | Accelerate, with an in-house planar solver (homography decomposition), checked against OpenCV `solvePnP` on the Mac | Four coplanar corners are a ~100-line solve; OpenCV would add a large C++ framework to the app |
| Record and bundle formats | SwiftProtobuf; protobuf (Python) | |
| Remote estimation client | One thin URLSession + Codable client with one small request builder per provider API (Anthropic, OpenAI) | Two small builders are less code than two SDKs, which differ and change often |
| LibreLinkUp client | Adapted from xDrip4iOS's follower (`LibreLinkUpFollowManager`, `LibreLinkUpModels`, `ConstantsLibreLinkUp`; GPL-3.0) | |
| Screenshot import | Port of `imgdatacollector` (INT-5.2) | |
| Launchers and links | App Intents; WidgetKit controls (`ControlWidget`); app-icon quick actions; URL links for widgets and notifications | |
| Depth, height and mask research | Published models evaluated first (TRN-3.6) | |
| Spelling, lint, CI | cspell (en-GB), SwiftLint, GitHub Actions | |

## Decisions

| Date | Decision |
|---|---|
| 2026-12-03 user | Build on others' work; write in-house only where that is demonstrably faster and simpler. Results first: licence is not a selection criterion, and less code wins. |
| 2026-12-03 user | Dependencies: GRDB.swift; Accelerate with an in-house planar PnP solver checked against OpenCV; one thin client for remote models; xDrip4iOS's LibreLinkUp client; App Intents and controls for launchers; cspell, SwiftLint and GitHub Actions. |
| 2026-12-03 user | Keep the product build, as simple as possible. |
| 2026-12-03 | Remote estimation is one Settings switch, off by default, and sends only the meal photo with the baseline's outlines and measurements. |

## Open

| ID | Item | Closes when |
|---|---|---|
| PLT-O2 | CI (GitHub Actions) for every configuration | Runs on every change |
| PLT-O3 | Inline-colour check (a SwiftLint custom rule) | Runs in CI |
| PLT-O4 | Device check: a product build has no note affordance or field folders and gives the same estimates as a field build | Seen on the reference device |
