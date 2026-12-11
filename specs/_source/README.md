# Medata — Requirements

Medata helps people with type 1 diabetes (T1D) record meals, insulin, glucose and activity. It estimates a meal's carbohydrate from photos and works out the dose arithmetic from the user's own recorded data. It is an iPhone app.

This file holds the product-level requirements (`PRD`) every domain inherits, the glossary, and the rules for changing the set. Everything else lives in one domain file. These requirements and the design pages inform the specifications and task ledgers, which are built with `/starwave-tasks` and `/rune-tasks`.

**Origin.** Medata is a fresh start. From the original Medata (`~/repos/medata`) it takes only the brand and design pages (`design/`), the learnings from its model and data-training work (stated in place as measurements, rejected approaches and recipes), and its requirements.

## Domains

| File | Prefix | Owns | Common equivalent |
|---|---|---|---|
| [data.md](data.md) | DATA | Recorded facts and the decisions computed from them: event log, meals, corrections, glucose readings, current glucose and trend, dose calculation, scheduled doses, evidence programmes, the medreg boundary | Data requirements; decision support |
| [estimation.md](estimation.md) | EST | The on-device estimate: capture inputs, segmenter runtime, palette, geometry, food database, confidence, refusals, outcome records, remote estimation | Model serving |
| [training-pipeline.md](training-pipeline.md) | TRN | Datasets and licences, training, export, evaluation and promotion, β calibration, weighed benchmark, field feedback loop and corpus | ML data, training, evaluation, monitoring |
| [frontend.md](frontend.md) | UI | Every screen and widget, interaction budgets, copy, design system, accessibility | User-interface requirements |
| [integrations.md](integrations.md) | INT | Apple Health, LibreLinkUp, Libre screenshots and Bluetooth, Photos, notifications, remote model providers, medreg | External interfaces |
| [platform.md](platform.md) | PLT | Storage, privacy and security, permissions, licences, module boundaries, iPhone services, build, provenance, verification, process | Constraints, quality attributes, verification |
| [design/](design/MASTER.md) | — | Visual reference for `frontend.md`: tokens, per-screen pages, brand | Design system |

## Rules of this set

- **One place per rule.** A rule lives in the domain that owns its acceptance criteria and is cited elsewhere by ID (`DATA-12.3`); the prefix names the file. Design values (exact copy, spacing, colours) live in `design/` and are referenced, not restated.
- **Wording.** SHALL is mandatory, SHOULD is expected unless a recorded reason says otherwise, MAY is permitted. Conditions use EARS forms (`WHEN`, `WHILE`, `IF … THEN`, `WHERE`). One requirement states one testable thing.
- **Behaviour, not APIs.** Requirements state behaviour. The iPhone frameworks that supply each capability are listed once, in PLT-8.
- **IDs.** `PREFIX-n.m` for requirements, `PREFIX-On` for open items. A removed requirement or closed open item is deleted; its ID is not reused.
- **Decisions live with their domain.** Each domain ends with a *Decisions* table of the decisions in force: date and decision. Changing a decision rewrites its row in the same change as the requirements it governs. Superseded positions are not kept.
- **Evidence corrects requirements.** A measurement that falsifies a stated figure changes the requirement in place, citing the measurement.
- **Open work lives with its domain** in an *Open* table: what is unfinished and what closes it.
- **Summaries never override.** If this README, a design page or a handoff note disagrees with a domain requirement, the summary is wrong.

## 1. Purpose and audience

- **PRD-1.1** The product MUST serve people with T1D.
- **PRD-1.2** The primary outcome SHALL be a trustworthy carbohydrate figure for a meal, obtained faster than the user could estimate or type one, and a dose figure derived transparently from it and from recorded context (DATA-12).
- **PRD-1.3** Every record SHALL cost as few interactions as possible. Friction is a data-quality defect: an intermittent record biases every later analysis toward the days logging felt easy. Budgets are UI-16.
- **PRD-1.4** The suggestion is the point of the product: carbohydrate and dose figures SHALL be presented directly, without consent gates, intended-use gates or reassurance copy (PRD-6).
- **PRD-1.5** Parameter **fitting** (ratios, sensitivities, activity effects, any regression over history) SHALL stay in `~/repos/medreg`; the app computes only from configured parameters (DATA-16).

## 2. Scope

**In scope:** photo-based carbohydrate estimation, optionally assisted by a remote model on the user's own account; review and correction; manual intake and quick-add presets; insulin, glucose and activity records; glucose ingestion from Apple Health, LibreLinkUp, Libre screenshots, meters and hand entry; contextual dose calculation and scheduled-dose reminders; Home, Graph, Records, Settings and widgets; the developer field loop and tooling; privacy, security and licence compliance; on-device decryption of the Libre sensor; importing medreg's fitted parameters; alarms, or replacing the CGM vendor's hypo alarms;

**Out of scope until a recorded decision brings it in:** any platform other than iPhone; studying the vendor's Libre app; export archive; meals larger than one photo; automatic capture-path choice; portion photos in review;  automatic dose delivery or automatic dose recording (a person always confirms, including the one-tap scheduled `Log`); on-device parameter fitting; accounts, sign-up, cloud sync of Medata's records or a Medata backend; localisation of units or language.

## 3. Platform

- **PRD-3.1** Medata SHALL be a native iPhone app in Swift/SwiftUI, targeting the latest iOS release at the time of each build (iOS 27 on 2026-12-03), with no support for earlier releases. It works in portrait and landscape (UI-1.5).
- **PRD-3.2** The reference device for performance, latency and accuracy claims SHALL be **iPhone 16 Pro**.
- **PRD-3.3** iPhones without LiDAR SHALL be supported through the two-view + ID-1 card path (EST-1.2), built on published two-view reconstruction with a reference card (EST-O3, EST-O5). Until that path measures height, its estimates are degraded (EST-12.8). With remote estimation on, a capture is never blocked for lack of depth (EST-19.7).

## 4. Offline-first estimation; remote estimation

- **PRD-4.1** A complete carbohydrate estimate SHALL always be obtainable with no network connection, from the bundled model and food database. This on-device estimate is the **baseline**.
- **PRD-4.2** The system MAY send each capture to a remote vision model, with the baseline's numbered outlines and measured volumes, and apply the model's own per-food estimate (EST-19). The measurements are sent so that a fast, inexpensive model gives a good answer. The user corrects any figure that is clearly wrong.
- **PRD-4.3** Remote calls SHALL use the user's own API key and the model the user selects, shown wherever it is used (UI-12.5). Calls are not limited by count or cost (INT-10.4).
- **PRD-4.4** Remote estimation SHALL be an enhancement, never a dependency: WHEN the network or provider is unavailable, the on-device estimate SHALL appear within the provider's timeout and with no error for the remote failure.
- **PRD-4.5** Wherever a remote answer determines what is shown, the model SHALL be named by a small lowercase tag (UI-14.8).
- **PRD-4.6** Every remote answer SHALL be recorded with provider, exact model id, template version, request hash and time, beside the on-device estimate, so the baseline stays recoverable and the user can revert to it.
- **PRD-4.7** Sending anything off the device SHALL be one switch in Settings, off by default (UI-12.5, PLT-2.4).
- **PRD-4.8** Mac-side developer tooling MAY use any model, local or remote, under the developer's own accounts.

## 5. Units, language and locale

- **PRD-5.1** All quantities SHALL be metric with one canonical stored unit each: glucose mmol/L (never mg/dL), mass g, volume cm³, insulin U, carbohydrate ratio g/U.
- **PRD-5.2** No imperial units SHALL be stored and stored values SHALL NOT be converted; a source delivering mg/dL is converted once at ingestion (DATA-8.5).
- **PRD-5.3** All user-facing strings, logs, identifiers and documentation SHALL use Irish/British English spelling, checked in the build gate (PLT-14.1).
- **PRD-5.4** Dates and times SHALL be formatted in the `en_IE` locale through one shared formatter set. Other languages are out of scope.

## 6. Copy and tone

- **PRD-6.1** User-facing copy SHALL be the shortest phrasing that keeps its meaning. Verbatim strings are owned by the design pages (`design/`).
- **PRD-6.2** Screens SHALL carry no reassurance, disclaimer, consent, privacy-reassurance, data-preservation or coaching copy, and no intended-use gate.
- **PRD-6.3** These are functional accuracy signals, not disclaimers, and SHALL remain: the calibration banner, the liquid over-estimate flag, the very-low-confidence retake surface (`low confidence`), the placeholder chip on stub meals, the model tag, connection and staleness states, missing-input lines in a dose's working, and the working itself.
- **PRD-6.4** About SHALL be the only legal and attribution surface: licence attributions (PLT-6.1), a one-paragraph method summary, `Not a medical device`, and the processing line (PLT-2.5). It SHALL NOT say figures are "not for dosing".

## 7. Data integrity

- **PRD-7.1** Original computed values SHALL never be overwritten: corrections are stored beside the original, and stored meals are never re-estimated when the pipeline changes.
- **PRD-7.2** Absent and zero SHALL be different facts everywhere: an unrecorded macro, duration, error or measurement is stored and shown as absent.
- **PRD-7.3** Every derived figure SHALL be traceable to its inputs: model version, food-database edition, palette version, β applied, calibration provenance, calculator version, build stamp, and any remote model identity.
- **PRD-7.4** A failure recording diagnostics, artefacts, bundles or notes SHALL NOT alter, delay or block the estimate or record it describes.
- **PRD-7.5** Assumed facts SHALL never be stored as measured ones: an assumption (DATA-12.9) is labelled as such and creates no meal or insulin event.
- **PRD-7.6** A result SHALL NOT be hidden or withheld because it is uncertain; its provenance (degraded, model tag, confidence tier, assumption) is shown beside it. Only a refusal, where the maths is undefined or input absent (EST-16), withholds a figure.

## 8. Safety

- **PRD-8.1** The safety rules in this set SHALL be the dose limits (DATA-7.3, DATA-12), the degraded-estimate label (EST-12.8) and the refusal set (EST-16).

## 9. Success measures

- **PRD-9.1 (MVP)** On the reference device, one single-plate capture SHALL show a finite carbohydrate estimate from the bundled model, record the meal with its model lineage, and present a dose with its working. Neural-engine residency, β calibration, numeric accuracy and two-view capture are follow-up measurements, not MVP blockers.
- **PRD-9.2 (accuracy)** Target per-meal carbohydrate MAE ≤ ~13 g on weighed meals, always reported with completion rate and meal count (TRN-8); MAPE < 20 % is secondary. Neither is a build gate.
- **PRD-9.3 (effort)** The interaction budgets (UI-16) SHALL hold on device.
- **PRD-9.4 (estimation priority)** (1) volume correctness on both capture paths; (2) the review's swap-a-food-and-record loop, so a wrong class costs one or two taps; (3) segmenter mask quality measured class-agnostically, with a good ranked shortlist.

## Glossary

Domain-specific symbols (σ, β, ρ, κ, π_sup) are defined in [estimation.md](estimation.md).

| Term | Meaning |
|---|---|
| Baseline | The on-device estimate: segmenter, geometry and food database, with no network (PRD-4.1). |
| Capture path | `single_view_lidar` (one top-down photo plus depth; UI `1-VIEW`) or `two_view_sfs` (top-down plus oblique photos, volume by silhouette carving; UI `2-VIEW`). |
| Photo source | `camera` (Medata's measuring camera) or `library` (photos picked from the photo library, with no depth or AR tracking; EST-1.3, EST-1.4). |
| Detected food | All pixels the persisted mask assigns to one class; no per-instance identity. |
| Event log | The single `events` table (DATA-1). Event types: `meal`, `intake`, `insulin`, `bsl` (glucose), `activity`. |
| Correction overlay / corpus | Append-only display corrections of a meal (DATA-3) / one immutable-prediction, mutable-correction record per detected food, never discarded (DATA-4). |
| Remote estimation | One request per capture to a remote vision model, carrying the photo with the baseline's numbered outlines and measured volumes. The model's per-food names, grams and carbohydrate apply as a correction it authored (EST-19). |
| Model tag | The lowercase model name and version shown wherever a remote answer determined what is shown, e.g. `sonnet5.5` (UI-14.8). |
| Provenance (glucose) | `sensor` (CGM, screenshot) or `blood` (meter, hand entry). |
| Hold window | Period (default 15 min) during which a blood reading is reported as current glucose. |
| Band | Local-time segment selecting a ratio: overnight 00–05:59, breakfast 06–10:59, lunch 11–15:59, dinner 16–23:59. |
| Unoffset IOB | Insulin on board from boluses with no meal or intake within ±45 min. |
| Working | The tap-through arithmetic behind a dose figure. |
| Calculation snapshot | The versioned record of a dose calculation saved with the bolus the user actually took (DATA-7.5). |
| Weighed truth | Grams from a calibrated kitchen scale, resolved through the bundled food database; the only accuracy ground truth. |
| Completion rate | Completed ÷ attempted benchmark meals, reported beside every error figure. |
| Field / product profile | Builds with / without the developer feedback machinery (PLT-10). |
| Build stamp | `<sha>[-dirty]-<YYYYMMDD-HHMMSS>`, logged at launch and written on records. |
| Corpus | The Mac-side field corpus at `<repo-parent>/medata-corpus/`. |
| STOP task | A task needing a person or a physical device; agents prepare and wait, never simulate it. |
