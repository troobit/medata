# Decision Log: Estimation

## Quick Decisions

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| Q1 | 2026-12-04 | Estimation is one `requirements.md` with no sub-folders | 115 criteria in 14 sections; capture, review and remote estimation share the meal record and the correction rules, so splitting them would turn those into cross-folder links |
| Q2 | 2026-12-04 | Deleting a meal removes its artefacts, its corrections and its remote request's record with it | Product rule 15; nothing outlives the meal |
| Q3 | 2026-12-04 | Corrections and the per-food record of what was estimated and what it was changed to are one thing: the meal's corrections, kept beside the estimate | Two stores of the same fact need a rule for which one wins |
| Q4 | 2026-12-04 | Every estimate comes from the live camera; no photo is picked from the photo library | User decision |
| Q5 | 2026-12-04 | Phones without a depth sensor are not supported; scale always comes from depth, and there is no `Capture without depth` developer switch | User decision; with depth always present the switch has nothing to simulate |
| Q6 | 2026-12-04 | A stub meal is marked on its record and shows `Placeholder estimate` in meal detail only | Debug builds use the stub for every capture, so a marker on the review and on every list row would be noise |
| Q7 | 2026-12-04 | The capture surface has no motion-access state | iOS asks no permission for the motion data capture uses |
| Q8 | 2026-12-04 | Estimation owns one developer setting, `Oblique tilt unlocked`; weighed-mass entry, notes and capture bundles are training's, and `Weighed mass` sits on the review's and meal detail's menus | The switch changes how a capture behaves; the rest collect data about it |
| Q9 | 2026-12-04 | A liquid's volume is measured from its surface where depth gives one, and is otherwise left out; no vessel is recognised to assume a volume | The segmenter has no vessel entries, so a canonical pint or can could not be detected |
| Q10 | 2026-12-07 | The remote timeout is one user setting on the Remote estimation screen, 15 seconds by default and 5 to 60 in steps of 5; an answer that arrives after it is discarded | A vision model given a photo often takes longer than 5 seconds, and with no retry a short limit throws most answers away; the user can see and change the wait. Once it passes, the review has already shown the on-device estimate |
| Q11 | 2026-12-04 | The meal's remote record holds token counts and no cost or request hash | Providers report tokens, not prices; nothing in the app reads a hash |
| Q12 | 2026-12-04 | An authentication or payment failure is the outcome `refused` and is the only outcome Settings shows | It is the one failure the user can fix |
| Q13 | 2026-12-05 | There is no reference card in the app: scale comes from depth alone, and confidence is the geometric mean of the segmentation and geometry factors. Depth can still be checked against a card on the Mac, from a capture bundle that has one in the photo | Least code. Depth has been inaccurate in similar implementations, but an in-app card could only tint confidence; bundles keep the photos and depth, so the check can be written when it is needed |
| Q14 | 2026-12-06 | The confidence tier is shown only as the tint of the suggested dose and by name in its working, both dosing's; the review is the same at every tier, with no low-confidence prompt | The user judges the figure; a prompt that hides controls adds a step without adding information |
| Q15 | 2026-12-04 | The surface factor is multiplied by 0.8 when the surroundings stand in for the resting surface | A fixed, stated penalty keeps the tier testable; the value is provisional until measured against weighed captures |
| Q16 | 2026-12-04 | Rows keep their numbered order in the review and in meal detail | The number on a row matches the badge on the photo |
| Q17 | 2026-12-05 | The meal's fat total is shown on the mass line (`≈ 214 g on plate · 12 g fat`), on the review and on meal detail; protein, fibre and energy are shown nowhere, and there are no placeholder rows | The user wants fat beside the carbohydrate figure; one extra figure on a line that already exists costs no space, and both surfaces share the line |
| Q18 | 2026-12-04 | The shortlist is recent choices then the segmenter's other foods, with no further top-up | `All foods` follows it in the same sheet |
| Q19 | 2026-12-04 | The gram editor accepts 0 to 9,999 g | Every number field in the app has a stated range |
| Q20 | 2026-12-04 | A meal made without measurements has no confidence and no tier | Product rule 10: nothing was measured |
| Q21 | 2026-12-04 | The review's discard action is `Discard`, which closes the capture surface; `Retake` returns to the live camera | Nothing is stored before `Record`, so there is nothing to delete |
| Q22 | 2026-12-04 | An `Unknown food` has no carbohydrate value; a meal on which no food has a value has no total, shows no figure, and is recorded with the label `Record` | Product rule 10: absent is not zero |
| Q23 | 2026-12-04 | For the calibration signal a solid food with no factor counts as uncalibrated; liquids and `Unknown food` are not counted | A liquid has its own over-estimate signal and an unknown food has no mass for a factor to scale |
| Q24 | 2026-12-06 | A recorded meal offers every correction the review offers, by the same rules | A wrong food is often noticed after eating; a late fix still improves the record and the training labels, and one set of correction rules serves both screens |
| Q25 | 2026-12-04 | The review should appear within 30 seconds of the shutter (SHOULD), with no firmer figure | No measurement yet supports a tighter bound |
| Q26 | 2026-12-04 | The refusal table marks each refusal as happening at capture or at estimate | Training's capture bundles are written only for captures that reach the estimator |
| Q27 | 2026-12-04 | The remote model list is bundled as it stands; no score gates an entry | Training's scoring of remote models is a report |
| Q28 | 2026-12-07 | The food list is the 25 solids and 8 liquids named in 3.2; white and brown rice, and white and wholemeal bread, are separate entries | The list is the one the `research` branch's segmenter, mappings and food database were built against, so that evidence applies. Merging varieties whose carbohydrate for the same volume is within 15 % was considered and rejected: it would break that correspondence for a small saving in corrections |
| Q29 | 2026-12-07 | The whole-meal fraction is `Portion eaten`, in the menu of the review and of meal detail, not a control on the review; choosing a fraction MAY take one step more than opening the menu | Most meals are eaten whole, and a part-eaten meal is usually known afterwards; setting it on the recorded meal keeps the data right for later analysis even though the insulin has been given |
| Q30 | 2026-12-07 | A meal records no alcohol, though beer and wine are in the food list; alcohol is recorded on an intake or a quick-add preset | Alcohol enters no calculation ([dosing](../dosing/decision_log.md) Q39), and a quick-add already carries it for the drinks the user has regularly |
| Q31 | 2026-12-07 | 1-view is the default and is built without waiting for the volume smoke test. Volume measurement is one replaceable step, and 2-view is an addition to it: criteria 2.4, 4.5, 4.6, 13.9, the 2-view parts of 1.1, 2.1, 6.2, 7.1, 7.3 and 13.1, and training's per-path figures. Their build tasks are blocked by the verdict; until they are built the app has no path control and no `2-view` action. A verdict for a sweep is a new requirements change | The experiment needs ten weighed plates from the developer and must not hold up the app. 1-view from depth is needed whatever the verdict says |

## Decision 1: A meal is written when `Record` is tapped

**Date**: 2026-12-04
**Status**: accepted

### Context

The review sits between the estimate and the user's `Record`. The meal could be written when the estimate completes, or only when the user taps `Record`.

### Decision

Nothing about an estimate is stored until `Record` is tapped. `Record` writes the meal event, its artefacts, the corrections made in the review and the remote request's record together. `Retake`, `Discard` and closing the review drop the estimate. The review holds unsaved work, so a link that arrives during it is deferred (platform 6.10). Corrections made later in meal detail are written as they are made.

### Rationale

Records then holds only meals the user chose to record, and nothing has to be cleaned up after a retake or an abandoned review. `Record` is the one action that writes, as platform 6.14 to 6.16 require of every saving surface.

### Alternatives Considered

- **Store the meal when the estimate completes**: an interrupted review loses nothing - Rejected because a meal the user walked away from would sit in Records and count in dosing, and `Retake` would have to delete a record.

### Consequences

**Positive:**

- Every meal in Records was confirmed by the user.
- An estimate that is not recorded leaves nothing behind.

**Negative:**

- An estimate and its corrections are lost if the app is terminated during the review.
- The photos, depth and mask are held unsaved for as long as the review is open.

---

## Decision 2: The meal photo is kept only as a meal artefact

**Date**: 2026-12-04
**Status**: accepted

### Context

The review, meal detail, the export and a remote request all need the meal's photo. It could be kept in Medata's own storage, in the user's photo library, or both.

### Decision

A meal's photos are stored as its own artefacts when the meal is recorded, and deleted with it. Medata saves nothing to the photo library and asks for no photo-library permission for meals.

### Rationale

Platform 1.2 already keeps a meal's images as files. One copy that Medata owns makes deletion complete and needs no permission.

### Alternatives Considered

- **Save a copy to the photo library as well**: the user has the photo outside Medata - Rejected because it needs a permission, leaves a copy that deletion cannot remove, and fills the library with plate photos.
- **Keep the photo only in the library and reference it**: no copy in Medata - Rejected because showing it needs read access to the whole library and the meal would lose its photo when the user tidied their library.

### Consequences

**Positive:**

- The meal is complete in Medata's storage and in the export.
- Deleting a meal removes its photo.

**Negative:**

- A meal photo reaches the user's library only through the export archive.

---

## Decision 3: Food outlines are not edited in the app

**Date**: 2026-12-07
**Status**: accepted

### Context

The segmenter's outlines are sometimes wrong. An outline editor (brush, lasso, grow or shrink) would let the user fix one, and each fixed outline would be a pixel-level label the segmenter could be trained on. The existing correction, a change of food, trains only the class: its label is the user's food name over the model's own outline ([training 15.10](../training/requirements.md#15.10)), so it cannot teach a better boundary.

### Decision

The app has no outline editing. A wrong outline is absorbed by correcting the amount, a missed food by `Add a food`. Outline labels, when they are wanted, are made on the Mac from capture bundles, which hold the photo, depth and mask of each attempt.

### Rationale

The measured errors are elsewhere: on the `research` branch the resting-surface fit was the largest source of weighed error and the wrong food the next, larger than volume error on four of five weighed captures (`docs/agent-notes/research-branch-evidence.md`). A boundary error moves volume least, because food is thinnest at its edge and anything spilled onto the plate measures near zero above the resting surface. A finger-drawn outline at the table is a coarse label and costs the interactions product rule 3 exists to save; the same capture can be outlined more exactly on the Mac, only where a weighed capture shows it matters. An edited outline would also need the volume measured again from it, which the rule that estimated values never change (8.6) does not allow for.

### Alternatives Considered

- **Outline editor on the review and meal detail**: gives boundary labels from everyday use - Rejected because the labels are coarse, the error they address is not the one measured, and it adds re-measurement and a second mask to every meal record.
- **A one-tap `outline wrong` flag**: marks captures for later labelling - Rejected because a developer note with its screenshot already does this ([training 9.1](../training/requirements.md#9.1)).

### Consequences

**Positive:**

- The review keeps one kind of correction, food and amount, and the meal keeps one mask.
- No app code is spent on a label source that the bundles already allow.

**Negative:**

- Everyday use yields no boundary labels; the segmenter's outlines improve only from datasets and from captures outlined by hand on the Mac.
- Training has no label source for a hand-outlined capture yet; it is added when the weighed benchmark shows outlines limit accuracy.

---
