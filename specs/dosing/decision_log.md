# Decision Log: Dosing

## Quick Decisions

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| Q1 | 2026-12-04 | Band hours are local 00–06 overnight, 06–11 breakfast, 11–16 lunch, 16–24 dinner, and are not configurable | Stated here so the spec stands alone (set decision 2); the hours match the tool the user fits ratios with, so values transcribe unchanged |
| Q2 | 2026-12-04 | The insulin curve is fixed at peak 75 minutes and duration 360 minutes, with its formula and six check values in the requirements | One rapid-acting curve covers the insulin in use; check values make it testable without another repository. The formula is LoopKit's exponential insulin model (reference 1), used here with no delay |
| Q3 | 2026-12-04 | Each term is rounded to 0.1 U before it is combined; the dose is rounded once to whole units | The working's lines then always sum to the figure shown, and a displayed `3.5` can never round down |
| Q4 | 2026-12-06 | One assumed usual meal can be set (a time window and grams). A bolus in the window with no recorded food is treated as covering it: the usual meal's grams are counted as an intake at the bolus's time. The working and the snapshot say so, and no record is created | The user will sometimes forget to record a regular meal; the app must tolerate that and be plain that it happened |
| Q5 | 2026-12-04 | Ratios carry no record of where they came from | Parameters are typed by the user; nothing in the app reads their origin |
| Q6 | 2026-12-04 | Outcome scoring, fat and protein dosing and delayed doses are not requirements | They depend on months of recorded data, not on the app |
| Q7 | 2026-12-04 | The sheet's carbohydrate source is computed as the sheet opens, for the most recently saved meal or intake, until a bolus is saved | The value reflects glucose and insulin on board at the moment of dosing, follows a corrected total, and cannot seed two doses |
| Q8 | 2026-12-04 | `Adjust` outranks the carbohydrate source | The user asked for that scheduled dose by name |
| Q9 | 2026-12-04 | The last-dose source is read from the stored doses, not kept as a setting | It then follows edits and deletions with no rule of its own |
| Q10 | 2026-12-04 | `given N U` on meal detail is the sum of bolus doses within 45 minutes of the meal | A display rule only; no calculation uses the window |
| Q11 | 2026-12-04 | The suggested dose appears on meal review, meal detail and the carbohydrate amount form only; preset rows and Home show none | A preset tap writes at once, so a figure on the row could not be acted on before the write |
| Q12 | 2026-12-07 | The correction target is one value, 4.0–10.0 mmol/L; each of the four bands has its own sensitivity, 0.1–20.0 mmol/L per U, and its own ratio, 1.0–60.0 g/U; all to one decimal | Ranges wide enough for any real value and narrow enough to reject a slipped digit. Sensitivity to insulin changes through the day as the ratio does, so it uses the same bands; band hours stay fixed |
| Q13 | 2026-12-04 | An activity reduction of 0 per cent is the unset state; the working does not name it as missing | A kind with no reduction chosen has no effect, which is what 0 means |
| Q14 | 2026-12-04 | Seeded scheduled doses are switched off | Nothing comes due and no permission is asked until the user switches one on |
| Q15 | 2026-12-04 | At most four scheduled doses | With the largest repeat count, every schedule still has a full day of reminders within the system's limit of 64 pending notifications |
| Q16 | 2026-12-04 | No history of missed occurrences is shown or exported as records; a logged insulin dose keeps its link to the schedule and due time | A missed dose is visible as the absence of an insulin record |
| Q17 | 2026-12-06 | A dose entered by hand logs a scheduled dose's occurrence when it has the same kind, whatever the units, and its time is from 60 minutes before the due time until the occurrence ends. From more than 60 minutes up to 6 hours early the user is asked; earlier than that it is unrelated | A basal dose is taken early before a flight or bed, and a reminder for a dose already taken is noise. Within an hour the match is safe to assume; further out only the user knows. Units are not compared because a dose reduced on purpose is still that dose |
| Q18 | 2026-12-04 | The Home card's control is labelled with what it writes (`Log 15 U basal`); the notification action is `Log` under a title that names the dose | Platform 6.14 for the card; a notification action has room for one word |
| Q19 | 2026-12-04 | The suggested dose is one pill, tinted by the meal's confidence tier and neutral where there is none; the tier's name appears only in the working | Confidence has no element of its own |
| Q20 | 2026-12-04 | The reference instant follows the surface: now on the meal review and a new carbohydrate entry, the record's own time on meal detail and when an intake is edited | A meal is a record only once `Record` is tapped, so the review is always live |
| Q21 | 2026-12-04 | Deleting an insulin dose that was logged from a schedule leaves its occurrence ended | `Delete All Records…` then raises no card or reminder |
| Q22 | 2026-12-04 | If the write behind `Log` fails, the occurrence stays outstanding and its reminders continue | A dose that was not recorded is still due |
| Q23 | 2026-12-04 | The single glucose value used in the correction is called the correction target | It is not the target range, which is glucose's and exists only on the Graph |
| Q24 | 2026-12-04 | A backdated new intake takes its band from the entered time and its glucose and insulin on board from the present moment | The ratio belongs to when the food was eaten; the correction belongs to when the insulin is taken |
| Q25 | 2026-12-04 | Each ratio row also shows the ratio as units per 10 g | The user thinks in that form; showing both removes the inversion |
| Q26 | 2026-12-04 | A product name is 1 to 40 characters | The same bound as a preset name |
| Q27 | 2026-12-06 | After a new meal or intake (photographed, typed or quick-add) with a suggested dose of 1 U or more, the insulin sheet opens filled in | One tap then records the bolus; an unrecorded bolus is the gap that most weakens later analysis |
| Q28 | 2026-12-06 | A recent meal or intake with no bolus is named in the working (`no bolus recorded for 60 g at 13:05`); tapping the line opens the insulin sheet at that meal's time with its suggested dose, both changeable, and the calculation is kept as a snapshot. Nothing is assumed, and the time is not inferred from glucose | The user forgets doses and must be able to add them late, in one or two taps. The meal's time is a suggestion the user can correct; a time worked out from glucose movement would be a guess presented as a fact, since food and insulin move glucose together |
| Q29 | 2026-12-06 | A suggested dose can be a correction with no carbohydrate, shown on the insulin sheet (`0 U` included) and offered as its opening value when 1 U or more; how it is worked out is Decision 2 | A high reading or a missed dose is acted on in real time, and seeing what is already on board is what prevents over-correcting |
| Q30 | 2026-12-06 | Recent exercise reduces a positive correction by the same percentage and lookback that reduce meal coverage | One setting and one rule, leaning towards less insulin after exercise |
| Q31 | 2026-12-06 | Every constant and setting in the calculation is expected to be refined later from recorded data; the aim is glucose in range all the time. Each calculation acted on is kept as a snapshot with every input and the rule's version, including a dose added late from a `no bolus recorded` line | Refinement needs the inputs that were in force at the time. Nothing that could improve a later regression is dropped unless a decision here says so and why |
| Q32 | 2026-12-06 | A scheduled dose logged with `Log` is timed at the moment `Log` was chosen, not at its due time; the due time is kept on the insulin dose beside it and enters no calculation | The schedule is loose: the dose is taken when it is logged. The actual time is what insulin on board and later regressions need, and keeping the due time lets the gap between the two be measured |
| Q33 | 2026-12-06 | Scheduled doses follow the device's local clock through a time-zone change. The Home card gives the time since the latest dose of that kind. Nothing detects a zone change and nothing moves a schedule | The user sees a short or long gap and takes the dose early or late; `Log` records the real time (Q32). Detecting a zone change and asking, or holding a schedule on the old clock, is more code for a decision the user makes better |
| Q34 | 2026-12-06 | Basal insulin stays out of the suggested dose and no basal change is suggested, but every basal dose keeps its real time, its due time and the time zone it was recorded in | Early and late basal moves glucose through the day, and fitting basal from long-run data is a target for later. The data for it is kept from the first day so none is lost |
| Q35 | 2026-12-07 | The suggested dose is floored at 0 U once, after all five terms are added; no subtotal is floored and net insulin on board has no limit | A floor on a subtotal was considered and rejected: carbohydrate eaten to treat a low would be dosed for in full even while glucose was still low, because the negative correction would be discarded first. Added together, the terms give what glucose is expected to settle at: a low treated with the right amount suggests 0 U, and one treated with too much suggests the units for the excess, which is the rebound high. It is also one rule fewer |
| Q36 | 2026-12-07 | After a low with no carbohydrate recorded, Home shows one line asking for it, from 30 minutes to 24 hours after the low; tapping opens the carbohydrate sheet at the low's time, and `noeat` dismisses it. No notification | In a low the user is often in no state to record, but can give a good estimate afterwards (a juice box, a banana). Without that entry the next suggested dose and every later analysis miss the carbohydrate. It waits silently so it is a prompt to record, not an alert. `noeat` is kept because a low that resolved untreated is itself data. The label and the stored value are the same lowercase word so it is quick to pick out when scanning a large set of records |
| Q37 | 2026-12-07 | Unrecorded carbohydrate is not worked out from the rise in glucose | Glucose also rises with no carbohydrate, as in the early morning, and separating the two is a fitting problem for the recorded data, not a rule to write now. Every reading is stored at one a minute, with every dose, intake and the `noeat` choices, so it can be attempted later |
| Q38 | 2026-12-07 | Insulin doses are treated as adding together: a unit lowers glucose by the same amount whatever else is on board. No term makes later insulin stronger or weaker because of insulin already acting | This is how the systems the calculation is built on work ([references](../../docs/references.md) D1 to D3), and it is what lets an under-dosed meal come out right: the shortfall is counted once, part as glucose already risen and part as carbohydrate still to be covered. A search on 2026-12-07 found that effect rises in proportion to dose (D6), that insulin is weaker after sustained high glucose (D8, D9), and nothing for or against a change with insulin on board. These are listed for fitting from the recorded data in [docs/dosing-fit-targets.md](../../docs/dosing-fit-targets.md); each snapshot holds net insulin on board and the reading |
| Q39 | 2026-12-07 | Alcohol is recorded but enters no calculation and prompts no suggestion; an intake of 0 g with alcohol adds nothing to net insulin on board and gets no `no bolus recorded` line | Its effect on glucose overnight and on an evening long-acting dose is real, but its size for this user is unknown. The user adjusts for it by hand for now, and it is on the list to fit from the records ([docs/dosing-fit-targets.md](../../docs/dosing-fit-targets.md)) |
| Q40 | 2026-12-07 | Net insulin on board enters the calculation as two terms, insulin remaining and carbohydrate not yet covered, each rounded to 0.1 U on its own; the calculation has five terms and section 1 carries a worked table of it | The working shows the two as separate lines, and lines rounded separately must be the terms that are added or they do not sum to the result (Q3). How the dose is worked out must be readable in one place |
| Q41 | 2026-12-07 | A stored record takes its band from the time zone stored on it; a new entry and the present moment use the device's current zone | A lunch eaten in one zone stays a lunch after travel, so its suggested dose on meal detail and its share of net insulin on board do not change when the phone's clock does |
| Q42 | 2026-12-07 | The insulin sheet opens by itself, and the carbohydrate source applies, only for a meal or intake timed within the last 45 minutes; both are judged on the record's own time, and no record keeps the moment it was saved | A treatment for a low entered hours later must not prompt a dose for it. The time a record refers to is what matters; when it was typed is not kept |
| Q43 | 2026-12-07 | A `noeat` choice is its own small record holding the time of the low's first reading; it goes when that reading is deleted and is in the export. A preset tapped from the low line is stored at the time the sheet shows, the low's time unless changed | A low is worked out from readings and has no identity of its own, so the choice is tied to a reading. The best default time for a treatment (the low's start, or some minutes before glucose turns up) is not yet settled from published evidence and is open in the design's Not yet designed table |
| Q44 | 2026-12-15 | The dose rules carry no allowance, guard, question or prompt for records that may be incomplete: no meal-rise allowance, no limit on a pre-filled value, no question before pre-filling, no prompt about an unexplained rise, and the assumed usual meal (14.2) is as written | User decision: the user is the expert reading the figure and is in charge of it. The working shows where a figure comes from (section 7), so a figure made wrong by a missing record is seen and dismissed, and a dose that was not recorded is entered at its real time so the figure is worked out again. A working app with a figure that is sometimes wrong is worth far more than one held back by safeguards. What matters is that the stored record stays clean |
| Q45 | 2026-12-21 | A calculation holds only what changed it: an activity reduction of 0 per cent names no activity, and a meal or intake of 0 g is not an item of carbohydrate not yet covered | A snapshot is removed with any record it names (Decision 1), so naming a record that added nothing would lose the snapshot for nothing. The activities and intakes themselves stay in the records |
| Q46 | 2026-12-21 | Where the suggested dose was raised to 0 U, the amount removed is a term of the working's result line (`2.0 − 5.0 + 3.0 = 0.0 → 0 U`) | The lines then sum exactly to the result (7.1) with no exception |
| Q47 | 2026-12-21 | A `no bolus recorded` line tapped over a form that holds a typed amount closes the working and leaves the form as it was; the insulin sheet opens when that form is saved or closed. Over a form that holds nothing unsaved it opens at once | Typed input is never dropped by opening something else ([platform 6.10](../platform/requirements.md#6.10)), and the entry sheet shows one form at a time (platform 6.5) |
| Q48 | 2026-12-21 | A dose timed more than 60 minutes and up to 6 hours before a due time that has since passed is asked about as one entered before it is, while that occurrence is outstanding | 11.10 goes by the dose's own time, not by when it was typed. A basal dose taken at 14:00 and entered at 20:00 is as likely to be the 19:30 one, and without the question its card and reminders would stay for a dose already taken |
| Q49 | 2026-12-21 | On the day the clock goes forward, a scheduled time the clock skips (01:30) is due as the clock passes it (02:00); on the day it goes back, a time that comes twice is due at the first | Every schedule then comes due exactly once on each local day |
| Q50 | 2026-12-21 | A suggested correction of 1 U or more with no reading, target or sensitivity is named `correction`, with no glucose value | With an input absent the correction itself is 0 U (1.4, 4.4), so the units come from food with no bolus yet (5.6) and no reading entered them. `correction from 12.4` would name a value that was not used |
| Q51 | 2026-12-21 | A reminder that comes while the app is open is shown and sounds as at any other time | 12.1 has no exception for an open app, and iOS drops the notification unless the app asks for it. Home's card shows only on Home |
| Q52 | 2026-12-22 | The Home card's `Log` gives the success haptic when its dose is written, as every save does. The card and the low line give none when they appear, and `noeat` gives none | User decision. The control is the shared `SaveButton`, which gives success feedback after every write ([platform design](../platform/design.md), Saving), so a dose logged from Home feels like one saved from the sheet; 15.5 covers the low line |
| Q53 | 2026-12-22 | Reminders are time-sensitive notifications, not critical ones | User decision. A dose that is due is time-sensitive, and the reminder has to come through Do Not Disturb and stay on the lock screen. A critical alert needs an entitlement Apple grants per app |
| Q54 | 2026-12-23 | Home shows at most one scheduled dose: the one that came due most recently while it is outstanding, otherwise the next one where it comes due within 2 hours. `Log` and `Adjust` work on that next one too | User decision. Scheduled doses are reminders, not a core feature, and one card a day per schedule crowded Home. An earlier dose still outstanding when a later one comes due is past acting on from Home; its reminders still run. Showing the next dose 2 hours ahead lets it be logged when it is taken early |
| Q55 | 2026-12-23 | The card can be dismissed. A dismissal ends the occurrence and is kept only as the schedule's `loggedThrough`, not as a record | User decision. The dose may already be in through an entry the matcher did not link (11.9), or skipped. A record is written only where it serves the datasets the records feed, and a dismissed reminder does not: a missed dose stays visible as the absence of an insulin record (Q16) |
| Q56 | 2026-12-23 | No control on the scheduled-dose card is larger than a Home quick-entry button | User decision. Full-width controls made one card taller than the four quick-entry buttons together |
| Q57 | 2026-12-24 | For one second from a press of `Log` or `Dismiss` on the scheduled-dose card, the card takes no press. The next dose's card still shows at once | The next card has the same buttons in the same place, so the second tap of a double tap would log or dismiss a dose the user has not looked at. Considered: showing the next card a second later, which leaves Home without a dose it should show (11.8) |
| Q58 | 2026-12-24 | A new time clears the schedule's `loggedThrough`. A dose dismissed early and then moved comes due at its new time the same day; one logged early does not, as its link row still counts. A time changed and changed back is a new time as well | 11.3: a dose is first due at the next such time after its time was changed. A dismissal is of the time the dose had, and a logged dose is in the records. Considered: a second field for the dismissal, which the link row makes unnecessary |
| Q59 | 2026-12-27 | Home shows one low line at most, for the latest low, and an earlier low does not come back once a later one has replaced it | User decision that the lines do not stack; the same rule as the scheduled-dose card (11.8) |

## Decision 1: A snapshot belongs to its bolus and goes with any record it names

**Date**: 2026-12-11
**Status**: accepted

### Context

A bolus saved from a calculation carries a snapshot of that calculation, which names the meal or intake, the glucose reading, the activities, and the earlier boluses, meals and intakes behind net insulin on board, and holds their values. Records lets the user edit a saved insulin dose and delete any record. Deletion is final (product rule 15): nothing of a deleted record may remain, and a snapshot that named it would still hold its carbohydrate total or its glucose value.

### Decision

The snapshot belongs to its bolus. It is stored once and is not changed by an edit of that insulin dose or by a change to any record it names. It is removed when its bolus is deleted, and also, whole, when any record it names is deleted, an earlier bolus included. Removing a snapshot changes nothing else: the bolus stays as an ordinary insulin dose and every other record it named stays. An edit leaves the link to a scheduled occurrence alone.

### Rationale

A record is deleted because it was wrong, so a calculation made from it is not worth keeping as evidence for later fitting. Removing the whole snapshot keeps one rule and leaves no half-filled snapshot to interpret.

### Alternatives Considered

- **Keep the snapshot when a record it names is deleted**: Rejected because it would hold values of a deleted record, against product rule 15.
- **Keep the snapshot when an earlier bolus it counted is deleted**: the later dose really was worked out with that bolus counted - Rejected because the copy of the deleted bolus would outlive it, against product rule 15, and one rule for every named record is simpler than an exception for boluses.
- **Blank only the deleted record's values in the snapshot**: Rejected because the remaining terms would no longer add up to the stored result.
- **Drop or recompute the snapshot when the insulin dose is edited**: Rejected because a typing fix would destroy or falsify the only record of the calculation.
- **Re-open the occurrence when an edit changes the kind**: Rejected because a correction to a record would raise a reminder.

### Consequences

**Positive:**

- Deletion has no exception: nothing of a deleted record survives in another record.
- The original calculation survives corrections (product rule 9).

**Negative:**

- Deleting one activity or one glucose reading removes the calculation history of every bolus that used it; a bulk deletion of readings can remove many.
- Deleting one bolus removes the working of every later bolus that counted it as insulin on board.
- An insulin dose changed from bolus to basal keeps a snapshot, the one case of a basal dose holding one.

---

## Decision 2: Every suggested dose is worked out from net insulin on board

**Date**: 2026-12-06
**Status**: accepted

### Context

A suggested dose must not stack on insulin already acting, and must not be thrown by a meal that was already dosed for. It has to stay right when the user dosed late, forgot a dose, or forgot to record a meal. This holds for a dose with a meal and for a correction with none. The calculation must not depend on the output of earlier calculations, so that it can be refined and judged against recorded data.

### Decision

One term serves both cases. Net insulin on board is every recent bolus's remaining insulin, less the units every other recent meal and intake needed (its carbohydrate at its band's ratio, less the activity reduction in force at its time) remaining on the same curve. A suggested dose is meal coverage (none for a correction), less the activity reduction, plus the glucose correction, less net insulin on board. Only recorded events and settings are read.

### Rationale

A meal dosed for in full and on time contributes the same amount to both sums at every moment, so it cancels exactly and does not enter the next calculation. A meal dosed late, in part or not at all does not cancel: what is left over is counted, with its sign, and no rule asks what a dose was "for". Predicting where glucose will end up from the insulin and carbohydrate still to act, and dosing on that, is how the open-source closed-loop systems recommend a bolus (references 2 and 3); subtracting insulin still on board is the stacking guard a bolus calculator should have (reference 4). Using one curve for insulin and for carbohydrate is what makes the cancellation exact, and it adds no constant. One term for both cases means one calculation to build, test and later refit.

### Alternatives Considered

- **Leave out boluses taken within 45 minutes of other food**: a dosed meal is ignored by a time window - Rejected because a dose taken late for a meal is left out although its insulin is still to act and the meal's carbohydrate is mostly absorbed, which over-doses in exactly the forgetting case.
- **Count every recent bolus and no carbohydrate**: the simplest stacking guard - Rejected because a meal bolus then suppresses every later dose for hours, and uncovered carbohydrate from a missed dose is ignored.
- **Split each earlier bolus into a food part and a correction part from its snapshot**: Rejected because the calculation would then depend on an earlier calculation's output, and doses without a snapshot would need a second rule.
- **Convert an earlier meal's carbohydrate at its ratio alone**: Rejected because a dose reduced for exercise would look short, and the shortfall would be added back at the next calculation, undoing the reduction.
- **A separate, faster curve for carbohydrate**: closer to physiology, and what Loop does with a carbohydrate model adjusted from observed glucose (reference 2) - Not adopted yet because the curve differs by meal and has not been fitted to this user's data; it is the first refinement the recorded data should be used for.

### Consequences

**Positive:**

- One formula covers a meal, a high reading, a late dose, a missed dose and an unrecorded usual meal.
- Dosed meals cancel exactly; nothing is classified by intent and no time window enters the arithmetic.
- Every input is a recorded event or a setting, and the snapshot keeps them, so the carbohydrate curve and the other constants can be fitted later without losing history.

**Negative:**

- Carbohydrate is treated as absorbing on the insulin curve, which is slower than most meals. In the first hours after a meal glucose rises more than the model expects, so a dose worked out then is somewhat larger than a fitted carbohydrate curve would give.
- A meal eaten and not recorded cannot be allowed for, except the assumed usual meal.
- A recorded meal with no bolus raises every suggested dose for six hours until a dose is recorded for it; the working names it.

---

## References

Checked on 2026-12-06. Full citations, what was read of each, and which requirement each supports are in [docs/references.md](../../docs/references.md), under the same numbers prefixed `D`. That file also lists the dosing rules that have no published source.

1. LoopKit, `ExponentialInsulinModel.swift` (<https://github.com/LoopKit/LoopKit/blob/a7b43f4d8e3cfcafe287c96303be13aff23492cd/LoopKit/InsulinKit/ExponentialInsulinModel.swift>). Read. Peak 75 and duration 360 minutes are its `rapidActingAdult` preset. The fraction-remaining formula of requirement 5.1 is this model's `percentEffectRemaining`, term for term; Loop applies it after a 10-minute delay, which Medata does not.
2. LoopDocs, "Bolus Recommendations" and "Glucose Prediction" (<https://loopkit.github.io/loopdocs/operation/algorithm/bolus/>, <https://loopkit.github.io/loopdocs/operation/algorithm/prediction/>). Read. A bolus is recommended when the eventual glucose, predicted from insulin and carbohydrate effects, is above the correction target and active insulin will not cover it. Carbohydrate has its own absorption model, started 10 minutes after entry and adjusted from observed glucose.
3. OpenAPS, "Understanding the determine-basal logic" (<https://openaps.readthedocs.io/en/latest/docs/While%20You%20Wait%20For%20Gear/Understand-determine-basal.html>). Read in part. Dosing is driven by an eventual glucose, the estimate at the end of insulin action, from net insulin on board, sensitivity, carbohydrate ratio and carbohydrate impact.
4. Walsh J, Roberts R, Bailey T. Guidelines for optimal bolus calculator settings in adults. J Diabetes Sci Technol. 2011;5(1):129–135. doi:10.1177/193229681100500118. PMID 21303635. Abstract only. A bolus calculator should track residual bolus insulin and reduce its recommendation to limit stacking.
5. Schmidt S, Nørgaard K. Bolus calculators. J Diabetes Sci Technol. 2014;8(5):1035–1041. doi:10.1177/1932296814532906. PMID 24876436. Abstract only. Matching meal insulin to carbohydrate, glucose and activity is recommended; bolus calculators may improve control.
