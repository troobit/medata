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
- Medata saves nothing to the photo library; the only photo-library flow is the user picking Libre screenshots (glucose).
- Reading glucose values directly from the Libre 3+ is not blocked (user, 2026-12-04). Older notes saying on-device decryption is blocked on iOS are out of date; the tools are in hand and what is missing is the written instruction and process.
- No reference card in the app (estimation Q13, decided 2026-12-05 after removing, restoring and removing again): scale is from depth alone and confidence has no scale factor. The hedge against LiDAR inaccuracy is the capture bundle, which keeps photos and depth so a card in the photo can be checked on the Mac later. Do not re-add card detection without the user asking.
- `specs/volume-smoke-test/smolspec.md` is a one-off Mac experiment (ledger task 7) comparing single-shot, two-view and sweep volume measurement; its verdict decides estimation 4.4 to 4.6 and whether 2-view stays. MetaFood3D's RGB-D videos cannot feed it (no camera positions, depth stored as JPEG); the scanned meshes can.
- What was measured on the `research` branch, and where to read it, is indexed in `docs/agent-notes/research-branch-evidence.md`; `refresh` itself holds no code.
- Glucose has no Libre screenshot import (dropped 2026-12-05; the user has a better ingestion route not yet specified) and nothing in Medata uses the photo library. The glucose target range is user-set in Glucose settings.
- Refinement round of 2026-12-06 (decisions are in each spec's decision log): the user selects the `cgm` connection, sensor or LibreLinkUp, and the app never switches itself; the Graph never smooths or thins glucose; the review has no low-confidence prompt; `Portion eaten` and every review correction are available on a recorded meal; the insulin sheet opens filled in after any new carbohydrate record. Shutter gates, record-on-`Record`, and all existing scope stay as specified.
- Dosing uses one term, net insulin on board (dosing section 5, Decision 2 with checked references): remaining bolus insulin less the units earlier meals needed, remaining on the same curve. A meal dosed on time cancels exactly; there is no 45-minute food rule in the arithmetic (45 minutes survives only in display and assumed-meal matching). An earlier meal's need includes its activity reduction, or an exercise-reduced dose would be "repaid" at the next calculation. A suggested dose can be a correction with no carbohydrate. "Dose readout" was renamed "suggested dose" set-wide.

## References

- `docs/references.md` is the audit record of external sources: full citation, what was read and when (`Read` or `Abstract only`), and a table tying each source to requirement numbers. It also lists rules with no published source. A decision log cites it by number rather than repeating citations.
- On `refresh` it holds dosing only (D1 to D5). Estimation, dataset and library references are still in `docs/references.md` on `research` and are to be carried across when the rewrite closes.
- J Diabetes Sci Technol full text cannot be fetched by machine (PMC and Europe PMC both refuse); abstracts come from `https://www.ebi.ac.uk/europepmc/webservices/rest/search?query=DOI:<doi>&resultType=core&format=json`. Never attribute a claim to a paper's body on the strength of its abstract.

## Glucose granularity (2026-12-06)

- Every `cgm` reading the sensor gives is stored, one a minute; duplicates match per wall-clock minute (glucose 2.1, Q3). Size bounds follow: 1,000,000 events (records 9.8, 10.12; dosing 6.6) and 45,000 readings a month on the Graph (records 11.14). The time limits were carried over unchanged from the 5-minute figures and are unproven at this size; check them at design.
- Every event stores the time zone it was written in (records 1.7). Scheduled doses: `Log` is timed at the tap, due time kept beside it (dosing 11.5); a hand-recorded dose of the same kind logs the occurrence from 60 minutes early, and asks from 60 minutes to 6 hours early (11.9, 11.10).

## Dosing changes 2026-12-07

- Sensitivity is per band (dosing 4.2, 4.3), on the same four fixed bands as the ratios; the correction target is one value.
- The suggested dose has one floor at 0 U after all four terms are added (1.2, 5.6, Q35). There is no subtotal term and no limit on net insulin on board any more. A negative glucose correction therefore offsets uncovered carbohydrate, which is what makes a treated low come out right.
- Section 15: a low (run of readings under the target range's lower bound) with no carbohydrate recorded puts a silent line on Home; dosing owns it, glucose and README point to it. Inferring unrecorded carbohydrate from glucose rise is a named non-goal (Q37, dawn rise confound).
- `docs/dosing-fit-targets.md` lists what the dose rules simplify and what data is kept to fit each from the user's records later (carbohydrate curve, additivity, sensitivity at high glucose, lows, dawn rise, basal timing, exercise). Add a row whenever a dosing edge case is deferred to "fit it later". `docs/references.md` D6 to D11 hold the evidence searched on 2026-12-07.
- Alcohol (2026-12-07): an optional field on intakes and presets in standard drinks (records 3.2, 4.1, Q20); carbohydrate may be 0 g with it. It enters no calculation (dosing Q39). Rules that look for "a meal or intake" as carbohydrate (dosing 7.11, 15.1) say "carbohydrate above 0 g" so a spirit does not count.

## Glucose status colour (2026-12-07)

- Reverses the earlier "readings are never classified or coloured" rule. A reading is low, in range or high against the user's target range (glucose 9.3); the current glucose value on Home and the widgets, and the value on each Records glucose row (records 9.9; collapsed runs uncoloured), is red, green or amber (9.4, tokens `glucoseLow`, `glucoseInRange`, `glucoseHigh` in MASTER.md). Lock Screen and tinted widgets have no colour and show the value alone (9.5). Colour is the only effect: no glyph, label or alert (9.6).
- The Graph's glucose line stays series red (platform Q8) and is not coloured by status; the shaded band shows status there. That is named in the glucose non-goals.

## Renumbering and estimation edits (2026-12-07)

- Criteria and decision IDs are kept contiguous. On 2026-12-07 the gaps were closed in glucose (old sections 8 to 13 are now 7 to 12), dosing section 5, estimation sections 1, 3, 4 and 11, and the Q IDs of the glucose, platform and records logs. A number quoted from before that date may be off; check it against the file. When a criterion or decision is removed, renumber and fix every reference in the same change (links, bare numbers in the spec's own files, decision logs, `docs/references.md`, `docs/dosing-fit-targets.md`, `specs/tasks.md`, these notes).
- Records decision "no time zone is stored" was removed as no longer in force; records 1.7 stores it.
- Estimation: the remote timeout is one user setting on the Remote estimation screen (13.10; 15 s default, 5 to 60), not a per-model value. A meal records no alcohol (non-goal, Q30); alcohol lives on intakes and quick-adds. A request after a refusal carries no volumes and no scale (12.8). `Portion eaten` and record is allowed 5 interactions.

## Visual pages (2026-12-07)

- `specs/platform/visual/pages/*.md` no longer prescribe layout: no diagrams, positions or sizes. Each holds only copy, state and priority tables and token use that requirements point to (platform decision Q10). `MASTER.md` tokens and `components.md` (Apple iOS UI kit mapping, shared elements) are the default starting point, not a limit: a custom element is allowed where it serves the user better and is listed in `components.md` with its reason (platform 9.3); colours and other values still live only as tokens (9.1, 9.2), so a new one is added to `MASTER.md`. Do not add layout back to a page; a builder chooses it.
- Still unworded in `meal-review.md`: the softened calibration signal and the liquid over-estimate signal. `capture.md` has no blocked-shutter chip for food nearer than 25 cm (only `too far`).
