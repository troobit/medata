# Medata

Medata is an iPhone app for people with type 1 diabetes. It records meals, insulin, glucose and activity, estimates a meal's carbohydrate from photos, and works out the dose arithmetic from the user's own recorded data.

These specs are the source of truth for the app. A disagreement between code and spec is a defect.

Why Medata exists and where it is heading is in [docs/drivers.md](../docs/drivers.md): one place, owned by the user, for every measurement about them. The specs cover what is built now, and are arranged so that a further kind of data is an addition, not a rework.

## Map

Each folder is one spec. Read them in this order; each builds on the ones above it.

| Spec | Owns |
| --- | --- |
| [platform/](platform/) | Builds and developer mode, storage, privacy, credentials, permissions, licences and About, module boundaries, the app shell (tabs, links, launchers, Settings), and the design system. Visual reference in [platform/visual/](platform/visual/MASTER.md). |
| [records/](records/) | The event log; hand entry of carbohydrate, insulin, glucose and activity; quick-add presets; the Records timeline; the Graph; deletion; the export archive. |
| [glucose/](glucose/) | Glucose sources (Apple Health, LibreLinkUp, the Libre sensor), ingestion and deduplication, current glucose and trend, Home, the glucose widgets. |
| [dosing/](dosing/) | The dose calculation and its working, the suggested dose, the insulin sheet's opening value, insulin settings, scheduled doses and their reminders, and the Home line asking what was eaten for a low. |
| [estimation/](estimation/) | The capture surface, the on-device estimate (segmenter, reconstruction, scale, food database, confidence, refusals), the meal record, review and corrections, meal detail, remote estimation. |
| [lookup/](lookup/) | The carbohydrate of a food from its description, amount and place: its sources, servings, arithmetic, and what an online lookup sends. |
| [voice/](voice/) | Recording by voice: Siri, the user's own shortcuts, dictation on the entry sheet, quick adds from what was recorded, and what is kept of each spoken request. |
| [training/](training/) | Everything that produces or judges what the estimator ships: datasets, training, export, calibration, the weighed benchmark, the model host, the phone runner, the trial copy, and the developer field loop. Mac and developer mode only. |

Every spec folder holds the same files:

| File | Answers |
| --- | --- |
| `requirements.md` | What the app must do, as numbered, testable statements. |
| `design.md` | How it is built: architecture, interfaces, data models, test strategy. |
| `tasks.md` | What is built and what is left, as a checklist ([Changing a spec](#changing-a-spec)). |
| `decision_log.md` | Why, for the choices that could have gone another way. |

## Rules of this set

- **One owner per rule.** A rule is written once, in the spec that owns it. Other specs link to it (`[dosing 3.2](dosing/requirements.md#3.2)`) and never restate it. The map above settles ownership; a rule that fits two specs belongs to the one whose behaviour it changes.
- **The current rule only.** `requirements.md` and `design.md` state what is true now. They carry no change notes, superseded positions or accounts of how a rule was reached. A measurement appears only as the constraint it imposes.
- **Decisions are logged once.** A choice that could have gone another way is one entry in the owning spec's `decision_log.md`, with its alternatives and consequences; minor resolutions are rows in its table. Choices that span specs are in [decision_log.md](decision_log.md) beside this file. Every entry describes a decision in force: a changed decision is edited in place, and one that no longer applies is deleted.
- **Requirements state behaviour; designs state mechanism.** A framework, algorithm, schema or module name belongs in `design.md`.
- **Wording.** SHALL is mandatory, SHOULD is expected, MAY is permitted. Conditions use EARS forms (`WHEN`, `WHILE`, `IF … THEN`, `WHERE`). One requirement states one testable thing.
- **Numbering.** Requirements are numbered `n.m` within their spec. A removed requirement's number is not reused.
- **Open work is a task.** Anything unfinished or unmeasured is an entry in the owning spec's `tasks.md`, with what closes it.
- **Visual values live in `platform/visual/`.** Exact copy, spacing and colours are referenced from there, not restated in requirements.

## Changing a spec

The files are plain Markdown and are edited in any editor. A change to what the app does goes through them in this order, before the code:

1. `requirements.md`: add or edit the numbered statement. Give a new one the next free number in its section, with an anchor as its neighbours have: `4. <a name="2.4"></a>The system SHALL …`. Search for the number of any you change or remove (`grep -rn '2\.4' specs docs`), as other files refer to it.
2. `design.md`: say how it is built, and under Testing Strategy how it is tested.
3. `decision_log.md`: where there was a real choice, add an entry, or a row to its table, with what was rejected and why.
4. `tasks.md`: add the work.

A task is a list item with a number, a status box and indented details:

```markdown
- [ ] 26. Show the build stamp on the Developer page
  - The value About shows, as a row at the end of the list.
  - Ends with make test and make lint passing.
  - Requirements: [5.1](requirements.md#5.1)
```

`[ ]` is open, `[-]` in progress, `[x]` done. A subtask is `- [ ] 26.1. …`, indented by two spaces. `Blocked-by` names a task to finish first and `Stream` the group of tasks one worker takes; both are optional, and so is the `<!-- id:… -->` comment that `Blocked-by` refers to. A task is checked off in the commit that finishes it.

`grep -nE '^ *- \[[ -]\]' specs/*/tasks.md` lists all open work, and prints nothing when there is none. [`rune`](https://github.com/arjenschwarz/rune) edits the same files from the command line (`rune list <file> --filter pending`, `rune complete <file> <number>`); it is a convenience, not a requirement.

## Closing a spec

A spec is closed when it has no open task, its build is merged into `integration`, and the phone checks listed in its `design.md`, under Testing Strategy, have been made from a `phone-test-<n>` tag. Whoever makes them writes the tag and the date here. What the phone shows after that goes back into the spec as new tasks.

| Spec | Open tasks | Phone checks made |
| --- | --- | --- |
| platform | none | not recorded |
| records | none | not recorded |
| glucose | none | not recorded |
| dosing | none | not recorded |
| estimation | none | not recorded |
| lookup | part of [the follow-up](lookup/tasks-followup.md) | not recorded |
| voice | [the follow-up](voice/tasks-followup.md) and [the tasks after the lookup](voice/tasks-after-lookup.md) | not recorded |
| training | none | not recorded |

## Scope

**In scope:** photo-based carbohydrate estimation on device, optionally assisted by a remote model on the user's own account; review and correction; manual intake and quick-add presets; recording by voice; looking up a food's carbohydrate; insulin, glucose and activity records; glucose from Apple Health, LibreLinkUp, the Libre sensor read directly, meters and hand entry; dose calculation and scheduled-dose reminders; Home, Graph, Records, Settings and widgets; an export archive of the user's records; the developer field loop and training tooling.

**Out of scope:** any platform other than iPhone; glucose alerts or alarms of any kind; automatic dose delivery or recording (a person always confirms); fitting dosing parameters on device; importing dosing parameters from a file or another tool (the user types them in Settings); accounts, sign-up, cloud sync or a Medata backend; localisation of units or language.

## Product rules

Every spec inherits these.

1. **Audience.** Medata serves people with type 1 diabetes.
2. **Outcome.** The product delivers a trustworthy carbohydrate figure for a meal faster than the user could estimate or type one, and a dose figure derived transparently from it and from recorded context.
3. **Effort.** Every record SHALL cost as few interactions as possible. An intermittent record biases every later analysis toward the days logging felt easy.
4. **Directness.** Carbohydrate and dose figures SHALL be presented directly, with no consent gate, intended-use gate, disclaimer, reassurance or coaching copy. Copy is the shortest phrasing that keeps its meaning. About is the only legal and attribution surface.
5. **Platform.** Medata SHALL be a native iPhone app targeting the latest iOS release at the time of each build. The reference device for performance, latency and accuracy claims is iPhone 16 Pro.
6. **Offline first.** A complete carbohydrate estimate SHALL always be obtainable with no network connection. Anything Medata sends off the device is switched on by the user, and is off by default.
7. **Units.** All quantities SHALL be metric with one stored unit each: glucose mmol/L, mass g, volume cm³, insulin U, carbohydrate ratio g/U, alcohol standard drinks (10 g of alcohol each). A source delivering another unit is converted once, at ingestion.
8. **Language.** All strings, logs, identifiers and documentation SHALL use Irish/British English. Dates and times are formatted in the `en_IE` locale.
9. **Originals are kept.** A computed value SHALL never be overwritten: corrections are stored beside the original, and a stored meal is never re-estimated.
10. **Absent is not zero.** An unrecorded value SHALL be stored and shown as absent.
11. **Traceability.** Every derived figure SHALL be traceable to the inputs and versions that produced it.
12. **Assumed is not measured.** An assumption SHALL be labelled as one and SHALL create no record.
13. **Uncertain results are shown.** A result SHALL NOT be withheld because it is uncertain; its provenance is shown beside it. A figure is withheld only where the maths is undefined or input is absent.
14. **Diagnostics never interfere.** A failure to record diagnostics SHALL NOT alter, delay or block the estimate or record it describes.
15. **Deletion is final.** WHEN the user deletes a record, the system SHALL remove everything Medata holds that belongs to it or derives from it (artefacts, corrections, diagnostics, capture bundles) and SHALL keep no copy. A photo in the user's own photo library is not Medata's and is left alone. Backups the user has already made to iCloud or a computer are outside Medata's reach.

## Glossary

Terms used across specs. A term's rules live in the spec named.

| Term | Meaning | Spec |
| --- | --- | --- |
| Baseline | The estimate made on device with no network. | estimation |
| Capture path | 1-view (one top-down photo) or 2-view (a top-down photo then an oblique one, with a card beside the plate on a phone with no depth sensor). Each path has its own estimate order. | estimation |
| Reconstruction | The shape of the food above its resting surface, made on device from the top-down photo alone. | estimation |
| Method | One way of getting a food's volume from a capture, such as `depth` or `card`; a build may carry more, and a blend of methods is one. Every method a capture allows is worked out and recorded. | estimation |
| Estimate order | For each capture path, the ranking of the methods and the remote entries shipped with a build; an entry moves up only when it beats the one above it on the same weighed meals. The first method the capture allows supplies the figures shown. | estimation |
| Detected food | All pixels the stored mask assigns to one food class. | estimation |
| Correction | A change to a meal's displayed foods or amounts, stored beside the original estimate. | estimation |
| Remote estimation | An optional request to a remote vision model for its own per-food estimate of a capture. | estimation |
| Model tag | The lowercase model name shown wherever a remote answer determined what is shown, e.g. `sonnet5.5`. | estimation |
| Degraded | An estimate made without some of its data, labelled with what was missing. | estimation |
| Event | One recorded fact: a meal, an intake, an insulin dose, a glucose reading or an activity. | records |
| Intake | Carbohydrate entered by hand or from a quick-add preset. | records |
| Provenance (glucose) | `cgm` (sensor) or `bgl` (meter, hand entry). | glucose |
| Hold window | The period during which a `bgl` reading is reported as current glucose. | glucose |
| Band | One of four fixed local-time segments of the day, each with its own carbohydrate ratio. | dosing |
| Net insulin on board | The part of earlier bolus doses still active, less recorded carbohydrate not yet covered by insulin. | dosing |
| Suggested dose | The dose Medata calculates for a carbohydrate total. Never a record; the user records an insulin dose. | dosing |
| Working | The arithmetic behind a suggested dose, shown on tap. | dosing |
| Weighed truth | Grams from a calibrated kitchen scale; the only accuracy ground truth. | training |
| Developer mode | A Settings switch, off by default, that turns on the developer's data-collection tools. | platform |
| Build stamp | The identifier of a build, logged at launch and written on records. | platform |
