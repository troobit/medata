# Specs structure

- `specs/README.md` is the map: six capability specs (platform, records, glucose, dosing, estimation, training), read and built in that order. Each folder holds `requirements.md`, `design.md`, `tasks.md`. Visual reference lives in `specs/platform/visual/`.
- A rule has one owning spec; other specs link to it and never restate it. Specs split by layer (data / frontend / integrations) were rejected because one topic ended up in up to six files.
- Medata must not depend on medreg: constants (band hours, IOB curve) are stated in the dosing spec, and dosing parameters are typed in Settings, never imported.
- `specs/_source/` holds the pre-rewrite domain files as source material only. `specs/tasks.md` is the rewrite ledger listing which `_source` sections feed each spec. Both are deleted when the rewrite closes.
- Each spec keeps a short `decision_log.md` in starwave's format (full ADR entries for real trade-offs, Quick Decisions rows for minor resolutions; every entry must be a decision in force). Set-wide decisions are in `specs/decision_log.md`. `.agentic.json` sets `decision_mode: overwrite`, so a changed decision is edited in place. No history or rationale narrative goes in `requirements.md`, `design.md` or `README.md`.
- App source must be one file or folder per page, named as the user sees the page (platform requirements section 11).
- How-we-work rules go in a root `AGENTS.md`, not in specs.
- `rune batch` takes the JSON file as its positional argument, with the target ledger in the JSON `file` field.
- `rune batch` can reject an absolute path in the JSON `file` field ("path traversal attempt detected", seen when updating a file that has phases); run it from the repository root with a relative path. `add` operations accept `details` directly.
- rune does not treat a subtask as blocked because its parent is: `blocked_by` must be set on the subtasks themselves, or `rune streams` and `rune next` report them ready. In `specs/platform/tasks.md` each first subtask carries its parent's blockers and each later subtask is blocked by the one before it.
- For the initial build the task lists have no STOP tasks and no starwave `prerequisites.md` (a preference for this build, not a spec rule). Device checks are listed in each design's Testing Strategy and are run together on the phone at the end.
- Links out of `specs/platform/visual/`: to platform requirements `../requirements.md#n.m`, to another spec `../../<spec>/`; from `visual/pages/` add one more `../`. A spec that is not written yet is linked by folder only, never by an invented criterion number.
- Removing a task with `rune remove` renumbers the rest but does not fix task numbers quoted in other tasks' detail lines; grep for `task[s]? [0-9]` afterwards.
- The signing team, bundle identifiers, App Group and Keychain access group are in the platform design's Build table; they were carried over from the `research` branch so provisioning already exists.
- Shared terms across estimation and training: the estimator's list is the "food list" (version: "food-list version"); the food database's version is its "edition". "Class" is kept for a source dataset's own classes and per-class calibration.
- Nothing about an estimate is stored before `Record`, except what developer mode collects about the attempt (bundle, log entry, notes). A weighed record entered on the review is written by `Record`.
- Medata saves nothing to the photo library and reads nothing from it. Glucose has no screenshot import.
- Glucose values are read directly from the Libre 3+; on-device decryption is not blocked, the tools are in hand, and what is missing is the written instruction and process.
- The app has no reference card (estimation Q13): scale is from depth alone and confidence has no scale factor. The hedge against LiDAR inaccuracy is the capture bundle, which keeps photos and depth so a card in the photo can be checked on the Mac. Do not add card detection without the user asking.
- `specs/volume-smoke-test/smolspec.md` is a one-off Mac experiment (ledger task 7) comparing single-shot, two-view and sweep volume measurement; its verdict decides only whether 2-view (estimation 4.5, 4.6) stays or a sweep is added. 1-view is the default and is designed and built without waiting for it; only the 2-view build tasks are blocked by the verdict (estimation Q31). MetaFood3D's RGB-D videos cannot feed it (no camera positions, depth stored as JPEG); the scanned meshes can.
- What was measured on the `research` branch, and where to read it, is indexed in `docs/agent-notes/research-branch-evidence.md`; `refresh` itself holds no code.
- These notes, the specs and the decision logs state what is true at the last commit. Never write that something changed, was reversed, dropped, renamed or is "now" so: state the rule. The only place an abandoned option appears is a decision log's Alternatives Considered, with why it was rejected.

## References

- `docs/references.md` is the audit record of external sources: full citation, what was read and when (`Read` or `Abstract only`), and a table tying each source to requirement numbers. It also lists rules with no published source. A decision log cites it by number rather than repeating citations.
- On `refresh` it holds dosing only (D1 to D11). Estimation, dataset and library references are in `docs/references.md` on `research` and are to be carried across when the rewrite closes.
- J Diabetes Sci Technol full text cannot be fetched by machine (PMC and Europe PMC both refuse); abstracts come from `https://www.ebi.ac.uk/europepmc/webservices/rest/search?query=DOI:<doi>&resultType=core&format=json`. Never attribute a claim to a paper's body on the strength of its abstract.

## Numbering

- Criteria and decision IDs are contiguous. When a criterion or decision is removed, renumber and fix every reference in the same change (links, bare numbers in the spec's own files, decision logs, `docs/references.md`, `docs/dosing-fit-targets.md`, `specs/tasks.md`, these notes). Check a quoted number against the file before relying on it.

## Records and glucose

- Every `cgm` reading the sensor gives is stored, one a minute; duplicates match per wall-clock minute (glucose 2.1, Q3). Size bounds follow: 1,000,000 events (records 9.8, 10.12; dosing 6.6) and 45,000 readings a month on the Graph (records 11.14). The time limits are unproven at this size; check them at design.
- Every event stores the time zone it was written in (records 1.7) and no write time: a record has one time, the one it refers to.
- The user selects the `cgm` connection, sensor or LibreLinkUp, and the app never switches itself. The Graph never smooths or thins glucose. The target range is user-set in Glucose settings.
- A reading is low, in range or high against the target range (glucose 9.3). The current glucose value on Home and the widgets, and the value on each Records glucose row (records 9.9; collapsed runs uncoloured), is red, green or amber (9.4, tokens `glucoseLow`, `glucoseInRange`, `glucoseHigh` in MASTER.md). Lock Screen and tinted widgets have no colour and show the value alone (9.5). Colour is the only effect: no glyph, label or alert (9.6). The Graph's glucose line is series red (platform Q8); the shaded band shows status there.
- Alcohol is an optional field on intakes and presets in standard drinks (records 3.2, 4.1, Q20); carbohydrate may be 0 g with it. It enters no calculation (dosing Q39), and a meal records none (estimation Q30). Rules that look for carbohydrate (dosing 7.11, 15.1) say "above 0 g" so a spirit does not count.
- The export archive carries the records with their artefacts, the insulin settings, scheduled doses, target range, hold window, presets and `noeat` choices, and no credential (records 12.1).
- A build that adds an event type should keep the stored data; where that is not simple it is wiped (records 1.2, platform 1.4). Quick iteration comes first before release.

## Dosing

- Five terms, each rounded to 0.1 U, added and floored once at 0 U, then rounded to whole units: meal coverage, activity reduction, glucose correction, insulin remaining, carbohydrate not yet covered (dosing 1.1, 1.2, Q3, Q35, Q40). Dosing section 1 has a worked table; how the dose is worked out must stay readable in one place.
- Net insulin on board is insulin remaining less carbohydrate not yet covered, both on the same curve (section 5, Decision 2). A meal dosed on time cancels exactly. An earlier meal's need includes its activity reduction. A negative glucose correction offsets uncovered carbohydrate, which is what makes a treated low come out right. 45 minutes appears only in display, assumed-meal matching and the insulin sheet's opening rules.
- Sensitivity and ratio are per band, on four fixed bands; the correction target is one value (4.2, 4.3). A stored record takes its band from the time zone stored on it; a new entry uses the device's current zone (2.2, Q41).
- The insulin sheet opens by itself, and the carbohydrate source applies, only for a meal or intake timed within the last 45 minutes, judged on the record's own time (8.3, 8.6, Q42).
- Scheduled doses: `Log` is timed at the tap, due time kept beside it (11.5); a hand-recorded dose of the same kind logs the occurrence from 60 minutes early, and asks from 60 minutes to 6 hours early (11.9, 11.10).
- Section 15: a low with no carbohydrate recorded puts a silent line on Home. A preset tapped from it is stored at the time the sheet shows, the low's time unless changed. `noeat` is its own small record tied to the low's first reading (15.4, Q43). Inferring unrecorded carbohydrate from glucose rise is a non-goal (Q37, dawn rise confound). Open task (ledger item 4): find from published evidence the best default time for a low treatment.
- A dose snapshot is removed whole when any record it names is deleted; the bolus and every other record stay (13.4, Decision 1). A record is deleted because it was wrong.
- `docs/dosing-fit-targets.md` lists what the dose rules simplify and what data is kept to fit each from the user's records later. Add a row whenever a dosing edge case is deferred to "fit it later".

## Estimation and training

- The food list is the 25 solids and 8 liquids named in estimation 3.2 (Q28); it matches `MedataCore/Sources/Segmentation/ClassPalette.swift` on `research`, so that branch's mappings and evidence apply.
- The review has no low-confidence prompt. `Portion eaten` and every review correction are available on a recorded meal; `Portion eaten` and record is allowed 5 interactions. The remote timeout is one user setting (13.10; 15 s default, 5 to 60). A request after a refusal carries no volumes and no scale (12.8).
- A capture the phone refused and a remote model estimated keeps its bundle and log entry with the refusal's reason; once recorded it enters the corpus with that reason and yields training labels marked with it. It is not scored on the benchmark and counts as not completed (training Q23).
- A meal deleted on the phone has its corpus capture removed at the next pull (training 15.8, Decision 1).
- Licences and About are best effort: tooling never refuses; a licence outside the order is recorded by name and ranked strictest; a missing record becomes `licence not recorded` and About shows that line (training 2.4, 2.7; platform 8.4).

## Visual pages

- `specs/platform/visual/pages/*.md` hold only copy, state and priority tables and token use that requirements point to: no diagrams, positions or sizes (platform decision Q10). A builder chooses layout; do not add layout to a page. `MASTER.md` tokens and `components.md` are the default starting point, not a limit: a custom element is allowed where it serves the user better and is listed in `components.md` with its reason (platform 9.3). Colours and other values live only as tokens (9.1, 9.2), so a new one is added to `MASTER.md`.
- SF Symbols has no robot or shrug glyph (system catalogue, CoreGlyphs `name_availability.plist`); the capture `error` hint uses `figure.arms.open` followed by the kind of error.

## Widgets, launchers and links

- WidgetKit rations reloads (Apple: 40 to 70 a day for a frequently viewed widget). Not counted: app in the foreground, an active audio or navigation session, the Now Playing app, a reload caused by a button (app intent) on the widget, StandBy. Push updates for widgets need a server and are rationed too.
- The app requests a widget reload on every stored reading. Every layout has a refresh control showing only the `arrow.clockwise` symbol, no word, or the whole widget where there is no room; it refreshes in place (glucose 11.2, 11.6, Q21). To verify on the phone: that `accessoryCircular` and `accessoryRectangular` accept a button action while locked; Lock Screen accessory families carry a single tap target.
- A reading shows however old it is, with its age. Nothing hides, blanks or limits an old value, and staleness of an untouched widget is not measured.
- The Home Screen small layout has `Carbs`, `Insulin` and `Capture` buttons. `medata://entry/carbohydrate` opens the preset list (platform 6.7, 6.8).
- A widget may read the LibreLinkUp credentials and fetch within the app's request limits (glucose 11.5, Q16). Widgets never open the database (platform Decision 6: a SQLite file locked in a shared container gets a suspended app killed); that limits where the file is, not what a widget does. Widgets read the shared snapshot, a widget that fetched adds its readings to it, and the app stores them as records at its next run. `research` has this merge (`GlucoseSnapshotMergeTests`).
- Launchers are Capture and Log dose (platform 7.1). Glucose entry has a link and a Home button, and no launcher.
- The app icon has no badge (platform non-goal). A Live Activity is not wanted: the user finds it obtrusive. Options considered for minute-level display and not adopted: a silent mixable audio session (makes every reload free; battery and App Review cost), the icon badge, one silent notification replaced each reading, a calendar event.
