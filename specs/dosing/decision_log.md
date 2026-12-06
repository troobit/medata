# Decision Log: Dosing

## Quick Decisions

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| Q1 | 2026-12-04 | Band hours are local 00–06 overnight, 06–11 breakfast, 11–16 lunch, 16–24 dinner, and are not configurable | Stated here so the spec stands alone (set decision 2); the hours match the tool the user fits ratios with, so values transcribe unchanged |
| Q2 | 2026-12-04 | The insulin curve is fixed at peak 75 minutes and duration 360 minutes, with its formula and six check values in the requirements | One rapid-acting curve covers the insulin in use; check values make it testable without another repository |
| Q3 | 2026-12-04 | Each term is rounded to 0.1 U before it is combined; the dose is rounded once to whole units | The working's lines then always sum to the figure shown, and a displayed `3.5` can never round down |
| Q4 | 2026-12-04 | The assumed usual meal is not built | A preset records the meal in one tap, which removes the unrecorded food the assumption stood in for |
| Q5 | 2026-12-04 | Ratios carry no record of where they came from | Parameters are typed by the user; nothing in the app reads their origin |
| Q6 | 2026-12-04 | Outcome scoring, fat and protein dosing and delayed doses are not requirements | They depend on months of recorded data, not on the app |
| Q7 | 2026-12-04 | The sheet's carbohydrate source is computed as the sheet opens, for the most recently saved meal or intake, until a bolus is saved | The value reflects glucose and insulin on board at the moment of dosing, follows a corrected total, and cannot seed two doses |
| Q8 | 2026-12-04 | `Adjust` outranks the carbohydrate source | The user asked for that scheduled dose by name |
| Q9 | 2026-12-04 | The last-dose source is read from the stored doses, not kept as a setting | It then follows edits and deletions with no rule of its own |
| Q10 | 2026-12-04 | `given N U` on meal detail is the sum of bolus doses within 45 minutes of the meal | The same window as the food rule for insulin on board |
| Q11 | 2026-12-04 | The dose readout appears on meal review, meal detail and the carbohydrate amount form only; preset rows and Home show none | A preset tap writes at once, so a figure on the row could not be acted on before the write |
| Q12 | 2026-12-04 | The correction target is one value, 4.0–10.0 mmol/L, sensitivity 0.1–20.0 mmol/L per U, ratios 1.0–60.0 g/U, all to one decimal | Ranges wide enough for any real value and narrow enough to reject a slipped digit |
| Q13 | 2026-12-04 | An activity reduction of 0 per cent is the unset state; the working does not name it as missing | A kind with no reduction chosen has no effect, which is what 0 means |
| Q14 | 2026-12-04 | Seeded scheduled doses are switched off | Nothing comes due and no permission is asked until the user switches one on |
| Q15 | 2026-12-04 | At most four scheduled doses | With the largest repeat count, every schedule still has a full day of reminders within the system's limit of 64 pending notifications |
| Q16 | 2026-12-04 | No history of missed occurrences is shown or exported as records; a logged insulin dose keeps its link to the schedule and due time | A missed dose is visible as the absence of an insulin record |
| Q17 | 2026-12-04 | A dose entered by hand does not log an outstanding occurrence | Matching a hand entry to a schedule would be a guess; `Adjust` is the route |
| Q18 | 2026-12-04 | The Home card's control is labelled with what it writes (`Log 15 U basal`); the notification action is `Log` under a title that names the dose | Platform 6.14 for the card; a notification action has room for one word |
| Q19 | 2026-12-04 | The dose readout is one pill, tinted by the meal's confidence tier and neutral where there is none; the tier's name appears only in the working | Confidence has no element of its own |
| Q20 | 2026-12-04 | The reference instant follows the surface: now on the meal review and a new carbohydrate entry, the record's own time on meal detail and when an intake is edited | A meal is a record only once `Record` is tapped, so the review is always live |
| Q21 | 2026-12-04 | Deleting an insulin dose that was logged from a schedule leaves its occurrence ended | `Delete All Records…` then raises no cards or reminders |
| Q22 | 2026-12-04 | If the write behind `Log` fails, the occurrence stays outstanding and its reminders continue | A dose that was not recorded is still due |
| Q23 | 2026-12-04 | The single glucose value used in the correction is called the correction target | It is not the target range, which is glucose's and exists only on the Graph |
| Q24 | 2026-12-04 | A backdated new intake takes its band from the entered time and its glucose and insulin on board from the present moment | The ratio belongs to when the food was eaten; the correction belongs to when the insulin is taken |
| Q25 | 2026-12-04 | Each ratio row also shows the ratio as units per 10 g | The user thinks in that form; showing both removes the inversion |
| Q26 | 2026-12-04 | A product name is 1 to 40 characters | The same bound as a preset name |
| Q27 | 2026-12-06 | After a new meal or intake (photographed, typed or quick-add) with a dose readout of 1 U or more, the insulin sheet opens filled in | One tap then records the bolus; an unrecorded bolus is the gap that most weakens later analysis |

## Decision 1: A snapshot belongs to its bolus and never changes

**Date**: 2026-12-04
**Status**: accepted

### Context

A bolus saved from a calculation carries a snapshot of that calculation, which names the meal or intake, the glucose reading and the activities it used. Records lets the user edit a saved insulin dose and delete any record. An insulin dose logged from a scheduled occurrence carries a link to it.

### Decision

The snapshot belongs to its bolus. It is stored once, is not changed by an edit of that insulin dose or by a change to or deletion of any record it names, and is removed only when its bolus is deleted. An edit likewise leaves the link to a scheduled occurrence alone.

### Rationale

The snapshot records the calculation as it was made, not the insulin dose that was taken or the records as they now stand. Deleting a meal, intake, glucose reading or activity changes no other record, so deletion has one rule: a record goes with what belongs to it.

### Alternatives Considered

- **Remove the snapshot when its meal or intake is deleted**: Rejected because a deletion would then alter a different record.
- **Drop or recompute the snapshot when the insulin dose is edited**: Rejected because a typing fix would destroy or falsify the only record of the calculation.
- **Re-open the occurrence when an edit changes the kind**: Rejected because a correction to a record would raise a reminder.

### Consequences

**Positive:**

- One rule with no cases, for edits and deletions alike.
- The original calculation survives corrections (product rule 9).

**Negative:**

- A snapshot can hold the carbohydrate total and time of a meal that has since been deleted.
- An insulin dose changed from bolus to basal keeps a snapshot, the one case of a basal dose holding one.

---
