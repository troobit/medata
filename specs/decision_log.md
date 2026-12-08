# Decision Log: Medata specs

Choices that shape more than one spec. A decision inside one spec is in that spec's `decision_log.md`.

## Quick Decisions

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| Q1 | 2026-12-04 | The export archive is in scope | It is how the user takes their records out of the app |
| Q2 | 2026-12-04 | Medata raises no glucose alerts or alarms | Readings are recorded and shown; a status colour ([glucose 9.4](glucose/requirements.md#9.4)) is the only interpretation, and nothing interrupts the user |
| Q3 | 2026-12-04 | Glucose values are read directly from the FreeStyle Libre 3+ sensor | Scope ruling; the Libre 3+ is the sensor in use, and the trade-offs are recorded in the glucose spec's log |
| Q4 | 2026-12-04 | How work is carried out is in the repository's `AGENTS.md`, not in specs | Specs describe the app; agents load `AGENTS.md` in every session |
| Q5 | 2026-12-04 | A changed decision is edited in place (`decision_mode: overwrite` in `.agentic.json`) | An entry must always describe a decision in force; git keeps what it replaced |
| Q6 | 2026-12-04 | Glucose provenance is stored and shown as `cgm` or `bgl`, without explanation | The terms are standard to the app's audience |
| Q7 | 2026-12-04 | Medata is built so that further kinds of personal data can be added later (see `docs/drivers.md`): new data is a new event type and a new module, never a change to existing ones | The project's aim is one place for every measurement about the user; only carbohydrate, insulin, glucose and activity are in scope now |
| Q8 | 2026-12-05 | Fibre and energy are never shown or entered: no field, row or figure on any surface. An estimated meal still stores them from the food database | They are of no use to the user on screen and take space from carbohydrate and fat; they are kept because neither can be worked out from the other stored values, and energy carries alcohol, which later work on alcohol and insulin sensitivity may read |

## Decision 1: Specs are split by what the app does

**Date**: 2026-12-04
**Status**: accepted

### Context

The specs are the source of truth for the app and the place a person reads before agents build. A set of specs split by layer (data, estimation, training, frontend, integrations, platform) put single topics in many files: remote estimation was specified in six, the dose in four. Rules were cross-referenced by ID, restated in places, and contradicted each other.

### Decision

The top level of `specs/` is six specs named for capabilities: platform, records, glucose, dosing, estimation, training. Each owns its data, logic, screens and external connections. A rule is written once, in the spec that owns it; other specs link to it.

### Rationale

A reader looking for how dosing works finds all of it in one folder. A rule with one owner cannot be decided twice. Six names are few enough to hold in mind and to read as the map of the app.

### Alternatives Considered

- **Split by layer**: the six layer files rewritten in place - Rejected because a topic stays spread across files, which is what produced the duplication and contradictions.
- **About fourteen feature folders**: one per buildable slice (manual records, scheduled doses, two-view, graph, and so on) - Rejected because the top level stops being readable as a map, and small specs multiply cross-references.

### Consequences

**Positive:**

- One owner per rule, stated in the README map.
- Each spec can be designed and built in order, each standing on the ones before it.

**Negative:**

- Surfaces that show several capabilities (Home, Settings, the Graph) need an owner chosen for them; the map names it.
- Estimation is much larger than the others and may need sub-folders.

---

## Decision 2: Medata does not depend on medreg

**Date**: 2026-12-04
**Status**: accepted

### Context

medreg is a separate repository that fits dosing parameters (ratios, sensitivities) by regression over exported records. Medata's dose calculation uses values medreg also defines: the four time-of-day bands and the insulin-on-board curve. Requirements that defined these by pointing at medreg ("medreg's four boundaries") could not be read or tested without the other repository.

### Decision

Every constant Medata uses is stated in Medata's own specs. Dosing parameters reach the app only by the user typing them in Settings. Medata's only output towards medreg is the export archive, whose format Medata defines.

### Rationale

A spec must be readable, buildable and testable from this repository alone. The parameters are a handful of numbers, so typing them costs little, while an import would bind the two repositories' formats and release order together.

### Alternatives Considered

- **Define shared constants by reference to medreg**: Rejected because the requirement then states nothing on its own and changes when another repository does.
- **Import fitted parameters from a medreg file**: Rejected because it creates a format dependency for a few simple numbers.

### Consequences

**Positive:**

- The dosing spec is complete on its own.
- medreg can change without breaking Medata.

**Negative:**

- The band hours and insulin curve exist in two repositories and can drift; nothing in Medata detects that.
- The user transcribes parameters by hand.

---

## Decision 3: Deletion is final

**Date**: 2026-12-04
**Status**: accepted

### Context

Medata keeps several things beside a record: a meal's artefacts, its corrections, a per-food record of what was predicted and what the user corrected it to, diagnostic outcome records, and, in developer mode, capture bundles. Some of these are valuable as training and calibration data, and a rule that kept them after their meal was deleted would preserve that value.

### Decision

When the user deletes a record, everything Medata holds that belongs to it or derives from it is removed, and no copy is kept. The same holds for bulk deletion and for deleting what developer mode collected. A dose calculation's snapshot that names a deleted record is removed with it ([dosing 13.4](dosing/requirements.md#13.4)). A photo in the user's own photo library is left alone.

### Rationale

Delete must mean what it says. Data that outlives the record it describes is unowned residue: nothing on screen accounts for it, and it accumulates.

### Alternatives Considered

- **Keep correction and diagnostic records after their meal is deleted**: preserves every prediction-and-correction pair as training data - Rejected because retained data the user asked to delete is unacceptable.

### Consequences

**Positive:**

- One deletion rule for every spec, with nothing exempt.
- What the app stores is always accounted for by a record the user can see.

**Negative:**

- Training and calibration data from a deleted meal is lost, on the phone at once and in the developer's Mac corpus at the next pull ([training 15.8](training/requirements.md#15.8)).

---
