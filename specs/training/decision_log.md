# Decision Log: Training

## Quick Decisions

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| Q1 | 2026-12-04 | Training is one `requirements.md`; the field loop has no sub-folder | 111 criteria; the phone's collectors and the Mac tools that read them are specified together so their identities and joins agree |
| Q2 | 2026-12-04 | The estimation log is written only while developer mode is on | Platform 4.6: with developer mode off nothing the developer tools record is recorded |
| Q3 | 2026-12-04 | The only developer setting training defines is the `Capture bundles` switch | Bundles are hundreds of megabytes each; notes, the log and weighed records are small and always wanted |
| Q4 | 2026-12-06 | A bundle is skipped, not slimmed, when the phone has under 1 GB free | One rule with one recorded reason; a slimmed bundle cannot be replayed in full |
| Q5 | 2026-12-04 | Weighed truth is scale grams only; there is no `package` fidelity | The glossary defines weighed truth as grams from a kitchen scale |
| Q6 | 2026-12-04 | The weighed sheet's food list is what was on the plate: detected foods can be removed and database foods added. Weighing every food is optional; a record with every listed food weighed is complete, any other is partial | Truth must not depend on what the estimator happened to detect, and a rule that every food be weighed would mean most meals are not weighed at all |
| Q7 | 2026-12-04 | The benchmark scores the original on-device estimate, never a corrected or remote figure | It measures the baseline; remote models are scored by their own command on the Mac |
| Q8 | 2026-12-04 | Figures are reported per capture path and never pooled | A weighed capture is evidence only for the path it was made on |
| Q9 | 2026-12-04 | Comparing a candidate with the incumbent is a report (`worse`, `not worse`, `not measured`) and gates nothing; the developer decides what is bundled | Models change rarely and plates can be weighed only at home; a flag on what the evidence cannot yet substantiate is enough, and a gate with a bootstrap and verdict records is code the first build does not need |
| Q10 | 2026-12-04 | Held-out segmentation figures are reported for candidate and incumbent and gate nothing | Segmentation overlap does not measure carbohydrate error; the weighed benchmark does |
| Q11 | 2026-12-04 | A remote-scoring result is a report (`eligible`, `not eligible`, `not measured`); it does not fail a build | The provider list belongs to estimation, and remote estimation must be usable before a weighed corpus exists |
| Q12 | 2026-12-04 | A class is device-verified with five or more weighed corpus captures whose own fitted factor is within two standard errors of the class's factor | A stated, testable rule for "the phone agrees with the population fit" |
| Q13 | 2026-12-04 | Calibration statuses are `calibrated` and `uncalibrated` (factor 1) only | A pooled fallback factor adds a third state nothing reads |
| Q14 | 2026-12-07 | Licence strictness order: Apache 2.0, OGL v3, CC BY 4.0, CC BY-NC 4.0. A dataset or weights under any other licence is accepted, recorded by name and ranked strictest. A model or food database with no licence record is bundled with a record saying `licence not recorded`, which About shows | User decision: the working product is the aim and attribution is best effort; the tooling records and flags, it does not refuse. About still states truthfully what the build knows |
| Q15 | 2026-12-04 | The pull refuses when developer mode is off on the phone | The privacy table gives the wired pull the condition "developer mode on" |
| Q16 | 2026-12-04 | Removing pulled bundles from the phone is an option of the pull, and touches bundles only | Space is reclaimed without losing notes, the log or weighed records that the phone's Benchmark reads |
| Q17 | 2026-12-04 | Notes, bundles, log entries and weighed records linked to a meal are deleted with it; those of an attempt with no meal stay until the developer deletes collected data | Product rule 15 for the former; the latter belong to no record |
| Q18 | 2026-12-04 | Automatic food-database fixes, gap classification, alignment reports and the cycle ledger are not specified | They describe how field data is worked through, not what the tooling must produce |
| Q19 | 2026-12-04 | Weights entered on the meal review are held with the estimate and written by `Record`; `Retake` and `Discard` drop them | Nothing about an estimate is stored before `Record`, and a weighed record belongs to a meal |
| Q20 | 2026-12-04 | Only complete weighed records are scored by the benchmark and the comparison; a partial record gives calibration samples for the foods it weighs and is counted on the Benchmark screen | A meal total can be judged only when the whole plate was weighed; a single weighed food is still evidence for that food |
| Q21 | 2026-12-04 | A calibration is checked against the food database by density only; a change to how the estimator finds the resting surface is handled by refitting | Every food is measured from the same surface, so there is nothing per food to record |
| Q22 | 2026-12-04 | The estimation log's geometry values are those the meal already holds (estimation 8.2); no further internals are logged | Nothing extra is computed for the log |
| Q23 | 2026-12-07 | A capture the phone refused and a remote model then estimated keeps both: its bundle and log entry with the refusal's reason, and the remote answer. Once its meal is recorded it enters the corpus with that reason and yields training labels marked with it. It is not scored on the benchmark and counts as not completed | User decision: the phone's failures are the most useful training cases. The benchmark measures the on-device estimate, and this meal has none |

## Decision 1: Deleting a meal on the phone removes its corpus copy at the next pull

**Date**: 2026-12-07
**Status**: accepted

### Context

Deleting a meal removes its bundle, notes, log entry and weighed record from the phone (product rule 15). By then the developer may have pulled them to the Mac corpus, where they are training, calibration and benchmark evidence. The corpus is outside the app; nothing on the phone reaches it until the next pull.

### Decision

The next pull removes from the corpus the capture of every meal that has since been deleted on the phone, with everything joined to it, and reports each one. Captures whose meal still exists, and captures of attempts that never had a meal, are untouched. A corpus command also removes a named capture.

### Rationale

A meal is deleted because it was wrong, so its capture is not evidence worth training or scoring on. One meaning of delete, on the phone and on the Mac, is simpler than a mark the developer must remember to act on.

### Alternatives Considered

- **Keep the corpus copy and mark it deleted**: weighed evidence is never lost by an action on the phone - Rejected because an erroneous meal would stay in training and benchmark sets unless the developer removed it by hand.
- **Keep the copy but exclude it from every output**: Rejected because it stores data nothing uses.

### Consequences

**Positive:**

- Deleted means gone on the Mac as well, one pull later.
- A wrong capture cannot stay in a training or benchmark set by oversight.

**Negative:**

- Deleting a meal on the phone to tidy up destroys its weighed capture on the Mac at the next pull; a meal worth keeping as evidence must not be deleted.
- A model or calibration already built from a removed capture keeps what it learnt, and its lineage then names a capture the corpus no longer holds.

---

## Decision 2: Completion rate is counted from the estimation log

**Date**: 2026-12-04
**Status**: accepted

### Context

An error figure over completed meals alone hides refusals: an estimator that refuses hard plates looks more accurate. The completion rate must sit beside every error figure. A refused capture has no meal, so a weighed record, which belongs to a meal, cannot mark it as an attempt at a weighed meal.

### Decision

The completion rate for a capture path is the share of all attempts in the estimation log on that path, stub attempts excluded, that ended in an estimate. It is not limited to attempts at weighed meals.

### Rationale

Every attempt is already logged with its result, so nothing more is entered or stored. Everyday captures give a larger and less selected sample of refusals than weighed sittings do.

### Alternatives Considered

- **Weighed entry on the refusal screen, grouping attempts into one weighed meal**: completion measured on exactly the weighed meals - Rejected because it adds an entry surface and a grouping rule for a figure the log already gives.
- **No completion rate**: Rejected because the error figure would then reward refusing.

### Consequences

**Positive:**

- No extra work at the table; the figure appears as soon as there are attempts.

**Negative:**

- The error figures and the completion rate are over different sets of captures.
- Deleting collected data resets the rate, and attempts whose meal was deleted are not counted.

---
