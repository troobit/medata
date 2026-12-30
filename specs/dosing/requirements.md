# Dosing — Requirements

## Introduction

Dosing turns a carbohydrate total, or a glucose reading on its own, into a suggested dose by fixed arithmetic over the user's own settings and recorded events, and shows that arithmetic on tap. It also owns the value the insulin sheet opens with, the insulin settings, and scheduled doses with their reminders. The suggested dose is a calculation the user can check; a person always decides and records the insulin dose.

## Non-Goals

- Recording or delivering an insulin dose without the user's action.
- Fitting, learning or adjusting any dosing parameter on the device, and importing parameters; the user types them in Settings.
- Alerts, warnings, gates or refusals driven by glucose, net insulin on board or a suggested dose. The line of section 15 is a prompt to record carbohydrate; it carries no advice and is not a notification.
- Working out carbohydrate that was eaten and not recorded from the rise in glucose. A rise can come with no carbohydrate at all, as in the early morning, and telling the two apart needs fitting that is not yet done; every reading is kept so it can be.
- Advice, ranges, confidence figures or scoring of a suggested dose against its outcome.
- Fat and protein dosing, split or delayed doses, and reminders for anything other than a scheduled dose.
- Any term for alcohol in the suggested dose, and any suggestion to change a dose because of it. Alcohol is recorded on the intake ([records 3.2](../records/requirements.md#3.2)); its carbohydrate counts as any other.
- Configurable band hours, a configurable insulin curve, half-unit doses, and basal insulin doses in net insulin on board.
- Suggesting a change to a basal dose or its time, and any term for basal timing in the suggested dose. Each basal insulin dose keeps its own time, its due time where it has one (11.5) and the time zone it was recorded in ([records 1.7](../records/requirements.md#1.7)), so that this can be worked out from the records later.
- A record of a skipped or dismissed scheduled dose, asking why one was missed, a history of missed doses, and adherence figures.
- A suggested dose on Records rows, Graph rows, preset rows, Home or the widgets. This does not limit recorded insulin doses: every insulin dose is listed in Records and plotted on the Graph with its syringe symbol ([records 9.1](../records/requirements.md#9.1), [records 11.5](../records/requirements.md#11.5)). Home's scheduled-dose card shows a scheduled dose, not a suggested one.
- The insulin sheet's fields and ranges ([records 5.1](../records/requirements.md#5.1)), its save control ([records 5.3](../records/requirements.md#5.3)) and editing ([records 8.1](../records/requirements.md#8.1)).
- Which reading is the current glucose at an instant, and the target range ([glucose](../glucose/)).
- A meal's carbohydrate total, confidence tier and markers ([estimation](../estimation/)).
- Where Home places the scheduled-dose card ([glucose](../glucose/)).

## Requirements

### 1. Dose calculation

**User Story:** As a user, I want the dose for a carbohydrate total worked out the same way every time from my own numbers, so that I can trust and check it.

The **suggested dose** is the figure Medata calculates; it is never a record. An **insulin dose** is a recorded insulin event, which the user saves. The **subject** is the meal or intake whose carbohydrate total the suggested dose is for; a suggested dose with no subject is a **correction**, worked out for the present moment from glucose and insulin on board alone. The **reference instant** is the present moment on the meal review and on a new carbohydrate entry, and the record's own time on meal detail and when an intake is opened for editing.

**Acceptance Criteria:**

1. <a name="1.1"></a>The suggested dose SHALL be computed from five terms, each rounded to one decimal place of a unit, half away from zero, before it is used: meal coverage (2.3); the activity reduction (3.2, 3.4); the glucose correction (4.2); insulin remaining (5.4); and carbohydrate not yet covered (5.4).  
2. <a name="1.2"></a>The suggested dose SHALL be meal coverage, less the activity reduction, plus the glucose correction, less insulin remaining, plus carbohydrate not yet covered, or 0 U if that is negative, rounded once to whole units, half away from zero (`3.5` gives 4 U, `0.4` gives 0 U). Nothing else SHALL enter it, and no term SHALL be limited, floored or dropped before the five are added.  
3. <a name="1.3"></a>For a correction, meal coverage SHALL be 0 U, the activity reduction SHALL be as 3.4 gives, and the reference instant SHALL be the present moment. WHERE there is a subject and its carbohydrate total is absent, the system SHALL produce no suggested dose; [estimation](../estimation/) defines when a meal's total is absent.  
4. <a name="1.4"></a>IF an input to the activity reduction, the glucose correction or net insulin on board is absent, THEN that term SHALL be 0 U and the remaining terms SHALL still be computed.  
5. <a name="1.5"></a>The same subject, reference instant, recorded events and settings SHALL always give the same suggested dose.  
6. <a name="1.6"></a>The calculation SHALL use only records and settings on the device and SHALL give its result with no network connection.  
7. <a name="1.7"></a>Every suggested dose shown SHALL be computed from the events and settings as they stand when it is shown; computing one SHALL write nothing.  

The whole calculation, in the order it is done:

| Step | Term | How it is worked out | Example |
| --- | --- | --- | --- |
| 1 | Meal coverage | carbohydrate ÷ the band's ratio | 60 g ÷ 5.0 g/U = `12.0` |
| 2 | − Activity reduction | meal coverage × the greatest reduction in the lookback | 12.0 × 10 % = `1.2` |
| 3 | + Glucose correction | (reading − target) ÷ the band's sensitivity | (9.5 − 6.0) ÷ 2.5 = `1.4` |
| 4 | − Insulin remaining | each earlier bolus × the fraction of it still active, added up | 4 U × 0.450 = `1.8` |
| 5 | + Carbohydrate not yet covered | the units each earlier meal or intake needed × the same fraction at its age, added up | 2.0 U × 0.450 = `0.9` |
| 6 | Result | the five added, then 0 if negative | 12.0 − 1.2 + 1.4 − 1.8 + 0.9 = `11.3` |
| 7 | Suggested dose | rounded once to whole units | `11 U` |

In the example a 20 g snack two hours ago (2.0 U at 10.0 g/U) was dosed with 4 U: 1.8 U of that bolus is still active, of which 0.9 U is still needed by the snack, so 0.9 U counts against this dose.

### 2. Bands and ratios

**User Story:** As a user, I want a carbohydrate ratio for each part of the day, so that the suggested dose reflects how my insulin need changes through it.

**Acceptance Criteria:**

1. <a name="2.1"></a>The day SHALL be divided into four bands by local hour: overnight 00:00 up to 06:00, breakfast 06:00 up to 11:00, lunch 11:00 up to 16:00 and dinner 16:00 up to 24:00. A boundary hour belongs to the band it starts.  
2. <a name="2.2"></a>The band of a stored meal, intake or other record SHALL be taken from its time in the time zone stored on it ([records 1.7](../records/requirements.md#1.7)), so that a record keeps its band wherever the phone later is; the band of a new entry and of the present moment SHALL be taken in the device's current time zone. The ratio SHALL be that of the band of the subject's time.  
3. <a name="2.3"></a>Meal coverage SHALL be the subject's carbohydrate total in grams divided by the band's ratio in g/U.  
4. <a name="2.4"></a>Each band SHALL have one ratio from 1.0 to 60.0 g/U to one decimal place; until the user sets it, it SHALL be 10.0 g/U for overnight, lunch and dinner and 5.0 g/U for breakfast.  

### 3. Activity reduction

**User Story:** As a user, I want recent exercise to lower the meal coverage by an amount I chose, so that I do not have to remember to subtract it.

**Acceptance Criteria:**

1. <a name="3.1"></a>Each activity kind of [records 7.1](../records/requirements.md#7.1) SHALL have a reduction from 0 to 100 per cent in whole per cent, 0 until the user sets it.  
2. <a name="3.2"></a>The activity reduction SHALL be meal coverage multiplied by the greatest reduction among the kinds of the activities whose time ([records 7.4](../records/requirements.md#7.4)) lies within the lookback before the reference instant, the instant itself included; it SHALL be applied once, however many activities there are.  
3. <a name="3.3"></a>The lookback SHALL be a whole number of hours from 1 to 72, 36 until the user sets it.  
4. <a name="3.4"></a>For a correction, the activity reduction SHALL be the glucose correction, where it is positive, multiplied by the same greatest reduction of 3.2; where the glucose correction is zero, negative or absent it SHALL be 0 U.  

### 4. Glucose correction

**User Story:** As a user, I want the suggested dose adjusted for where my glucose is, so that a high or low reading is accounted for.

**Acceptance Criteria:**

1. <a name="4.1"></a>The reading used SHALL be the current glucose at the reference instant, as [glucose](../glucose/) defines it for any instant, provided its time is no more than 30 minutes before that instant.  
2. <a name="4.2"></a>The glucose correction SHALL be the reading less the correction target, divided by the sensitivity of the band the reference instant falls in (2.2); it MAY be negative.  
3. <a name="4.3"></a>The correction target SHALL be one value from 4.0 to 10.0 mmol/L. Each band SHALL have one sensitivity from 0.1 to 20.0 mmol/L per U. Each is to one decimal place and SHALL be absent until the user sets it, and the user SHALL be able to clear it.  
4. <a name="4.4"></a>WHERE the correction target, the band's sensitivity or a reading meeting 4.1 is absent, the glucose correction is absent (1.4).  

### 5. Net insulin on board

**User Story:** As a user, I want insulin I have already taken counted against the suggested dose, so that doses do not stack and a meal I have already dosed for does not change the next one.

**Acceptance Criteria:**

1. <a name="5.1"></a>The fraction of a bolus insulin dose remaining `t` minutes after its time SHALL be 1 for `t ≤ 0`, 0 for `t ≥ 360`, and otherwise `1 − S(1 − a)((t² ÷ (τ · 360 · (1 − a)) − t ÷ τ − 1) · e^(−t ÷ τ) + 1)`, where the peak is 75 minutes, the duration is 360 minutes, `τ = 75(1 − 75 ÷ 360) ÷ (1 − 2 · 75 ÷ 360)`, `a = 2τ ÷ 360` and `S = 1 ÷ (1 − a + (1 + a) · e^(−360 ÷ τ))`.  
2. <a name="5.2"></a>The fraction remaining SHALL be 0.930 at 30 minutes, 0.694 at 75, 0.450 at 120, 0.208 at 180, 0.073 at 240 and 0.014 at 300, each within 0.001.  
3. <a name="5.3"></a>A bolus insulin dose SHALL count only if its time is at or before the reference instant and less than 360 minutes before it; basal insulin doses SHALL NOT count.  
4. <a name="5.4"></a>**Insulin remaining** SHALL be the sum, over every bolus insulin dose that counts (5.3), of its units multiplied by its fraction remaining. **Carbohydrate not yet covered** SHALL be the sum, over every stored meal and intake other than the subject whose time is at or before the reference instant and less than 360 minutes before it, of the units it needed multiplied by the fraction of 5.1 remaining at the time since it. The units a meal or intake needed SHALL be its meal coverage (2.3) from its displayed carbohydrate total, less its activity reduction (3.2), each rounded as 1.1 says and both worked out with its own time as the reference instant. Each sum SHALL be added up unrounded and then rounded once (1.1). **Net insulin on board** is insulin remaining less carbohydrate not yet covered. No dose, meal or intake SHALL be left out because of what it was taken for.  
5. <a name="5.5"></a>A bolus the assumed usual meal covers (14.2) SHALL have the usual meal's grams counted in 5.4 as an intake at that bolus's time.  
6. <a name="5.6"></a>The two sums SHALL enter 1.2 as separate terms. Where carbohydrate not yet covered is the greater, net insulin on board is negative and raises the suggested dose, and a negative glucose correction SHALL count against it in full.  
7. <a name="5.7"></a>A suggested dose SHALL be computed only from recorded events and settings: it SHALL NOT read any earlier suggested dose, snapshot or term.  

### 6. Suggested dose

**User Story:** As a user, I want the dose beside the carbohydrate figure without asking for it, so that the number I need is already there.

**Acceptance Criteria:**

1. <a name="6.1"></a>Meal review, meal detail and the carbohydrate amount form SHALL show the suggested dose for the carbohydrate total they show, as whole units (`4 U`, and `0 U` when it is zero), with no action from the user. The insulin sheet for a new bolus SHALL show the correction's suggested dose the same way WHILE no carbohydrate source applies (8.3) and the glucose correction is not absent (4.4), `0 U` included, so that insulin already on board is seen before more is taken. No other surface SHALL show one.  
2. <a name="6.2"></a>WHERE there is no suggested dose (1.3), none SHALL be shown.  
3. <a name="6.3"></a>The suggested dose SHALL be one pill, the dose pill of [meal-review.md](../platform/visual/pages/meal-review.md), the same element on every surface 6.1 names. WHERE the subject is an estimated meal with a confidence tier ([estimation](../estimation/)), the pill SHALL be tinted by that tier; otherwise it SHALL be neutral.  
4. <a name="6.4"></a>The suggested dose SHALL carry only the units and its symbol: no verb, range, advice or tier name. It SHALL NOT be drawn larger than the carbohydrate figure.  
5. <a name="6.5"></a>On meal detail the suggested dose SHALL be labelled `suggested`, followed by `given N U` WHERE one or more bolus insulin doses have a time within 45 minutes, either side and inclusive, of the meal's time; N is their sum.  
6. <a name="6.6"></a>WHILE a suggested dose is showing, a change to its carbohydrate total, to a recorded event or to an insulin setting SHALL be reflected in it within 300 ms on the reference device with 1,000,000 glucose readings and 20,000 other events stored.  
7. <a name="6.7"></a>WHEN the suggested dose is tapped, the system SHALL show its working (section 7); the tap SHALL write nothing.  
8. <a name="6.8"></a>The suggested dose SHALL be shown whole and on one line, whatever is beside it; what follows a carbohydrate figure SHALL give way to it, on a line of its own beneath the figure where there is no room.  

### 7. Working

**User Story:** As a user, I want to see the arithmetic behind a suggested dose, so that I can check each number that went into it.

**Acceptance Criteria:**

1. <a name="7.1"></a>The working SHALL show, each on its own line and each to one decimal place: meal coverage with its grams, band and ratio, except for a correction, which has none; every further term that is not zero; the result before rounding; and the rounding step. The lines SHALL sum exactly to the result (`12.0 − 1.4 = 10.6 → 11 U`).  
2. <a name="7.2"></a>A ratio the user has not set SHALL be marked `default`.  
3. <a name="7.3"></a>The glucose correction line SHALL show the reading, its time and its provenance, `cgm` or `bgl`, with the correction target, the band and its sensitivity.  
4. <a name="7.4"></a>The activity reduction line SHALL show the percentage and the kind and time of each activity in the lookback whose kind has that percentage.  
5. <a name="7.5"></a>WHERE the suggested dose was raised to 0 U (1.2), the working SHALL show the amount removed.  
6. <a name="7.6"></a>The working SHALL name each absent input: `no target`, `no sensitivity`, `no reading in 30 min`.  
7. <a name="7.7"></a>For a meal, the working SHALL show the name of the meal's confidence tier, where it has one, and the meal's markers, as [estimation](../estimation/) defines them.  
8. <a name="7.8"></a>WHERE the suggested dose exceeds 60 U, the working SHALL show the exact figure.  
9. <a name="7.9"></a>The working SHALL state arithmetic and its inputs only, with no advice.  
10. <a name="7.10"></a>WHERE the assumed usual meal covered a bolus (14.2), the working SHALL show one line for it, marked `assumed`, with the usual meal's grams and that bolus's units and time (`assumed usual meal 40 g · 6 U at 07:40`).  
11. <a name="7.11"></a>For each stored meal or intake with carbohydrate above 0 g, other than the subject, whose time is within 360 minutes before the reference instant and which has no bolus insulin dose within 45 minutes of it either side, the working SHALL show one line naming it (`no bolus recorded for 60 g at 13:05`). Nothing SHALL be assumed for it; its carbohydrate is already counted as not yet covered (5.4).  
12. <a name="7.12"></a>WHEN a `no bolus recorded` line is tapped, the system SHALL open the insulin sheet for a new bolus with its time set to that meal's or intake's time and its value as the table in section 8 gives; the user MAY change both, and saving SHALL write an ordinary insulin dose at the time shown.  
13. <a name="7.13"></a>The working SHALL show net insulin on board as its two terms (1.1), one line each: insulin remaining, with each bolus behind it, its units, time and fraction remaining; and carbohydrate not yet covered, in units, with each meal or intake behind it and its grams, ratio, any activity reduction and fraction remaining.  

### 8. Insulin sheet opening value

**User Story:** As a user, I want the insulin sheet to open on the amount I am most likely to record, and to say where that number came from, so that most insulin doses are saved in one tap.

**Acceptance Criteria:**

1. <a name="8.1"></a>The insulin mode SHALL open with the kind bolus, or with the schedule's kind when opened by `Adjust` (11.6).  
2. <a name="8.2"></a>For a new insulin dose, the opening value SHALL be the first source in the table below that applies to the kind showing, and the line beneath the value SHALL name that source.  
3. <a name="8.3"></a>The carbohydrate source SHALL apply only to bolus and only WHILE the stored meal or intake with the latest time has a time no more than 45 minutes before the present moment, no bolus insulin dose has a time after it, and its suggested dose, computed as the sheet opens with the present moment as reference instant, is 1 U or more. A suggested dose above 60 U SHALL give 60.  
4. <a name="8.4"></a>WHEN the user switches kind before changing the value, the value and source SHALL be chosen again for the new kind; once the user has changed the value, the source line SHALL read `U` and a switch of kind SHALL keep the value.  
5. <a name="8.5"></a>WHEN the sheet opens on a stored insulin dose for editing, it SHALL name no source.  
6. <a name="8.6"></a>WHEN a meal has been written by `Record` on the meal review, or a new intake by saving the amount form or tapping a preset, and its time is no more than 45 minutes before the present moment, and its suggested dose is 1 U or more, the system SHALL open the insulin sheet for a new bolus as that surface closes, with the carbohydrate source's value (8.3); a meal or intake timed earlier than that, as one entered afterwards for a low (15.3), SHALL NOT open it; dismissing the sheet SHALL write nothing, and the opening value SHALL stay available under 8.3. Editing a stored intake SHALL NOT open it.  

| Order | Source | Value | Source line |
| --- | --- | --- | --- |
| 1 | Opened by `Adjust`, for the schedule's kind | The schedule's units | `scheduled basal` or `scheduled bolus` |
| 2 | Opened from a `no bolus recorded` line (7.12), and that meal's or intake's suggested dose, computed with its own time as the reference instant, is 1 U or more | That suggested dose; 60 where it is above 60 U | `for 60 g at 13:05` |
| 3 | Carbohydrate (8.3) | That subject's suggested dose | `from 60 g at 5 g/U`, followed by the meal's markers that the working shows (7.7) |
| 4 | Correction: kind bolus, and the correction's suggested dose is 1 U or more | The correction's suggested dose; 60 where it is above 60 U | `correction from 12.4` |
| 5 | A stored insulin dose of that kind exists | The units of the one with the latest time | `last bolus` or `last basal` |
| 6 | Otherwise | 5 U | `U` |

### 9. Calculation snapshot

**User Story:** As a user, I want an insulin dose I recorded from a calculation to keep that calculation, so that I can later see what it was based on.

**Acceptance Criteria:**

1. <a name="9.1"></a>WHEN a new bolus insulin dose is saved from a sheet whose opening value came from the carbohydrate source, the correction source or a `no bolus recorded` line (7.12), whatever units were saved, the system SHALL store with it the calculation as it stood when the sheet opened.  
2. <a name="9.2"></a>The snapshot SHALL hold: the version of the calculation rule; the subject's identity, time and carbohydrate total; the reference instant; the band, its ratio and whether the ratio was a default; the glucose reading with its time and provenance (`cgm` or `bgl`); the correction target, and the sensitivity with its band; the activity reduction percentage, the lookback and the identities of the activities behind it; net insulin on board as its two sums (5.4) with the doses, meals and intakes behind them; every term; each absent input; each bolus the assumed usual meal covered (14.2), with the usual meal's grams; the result before rounding; and the whole-unit suggested dose.  
3. <a name="9.3"></a>A basal insulin dose, and an insulin dose saved from any other source, SHALL have no snapshot.  
4. <a name="9.4"></a>A snapshot SHALL NOT change once stored: editing its insulin dose ([records 8.1](../records/requirements.md#8.1)), and changing the meal, intake, glucose reading or activities it names, SHALL leave it as it is. Deleting one of them removes the snapshot (13.4).  
5. <a name="9.5"></a>Editing a stored insulin dose SHALL create no snapshot and SHALL leave its link to a scheduled-dose occurrence (11.5) as it is.  
6. <a name="9.6"></a>A version of the calculation rule SHALL identify one set of the rules in sections 1 to 5; two builds whose rules differ SHALL write different versions.  

### 10. Insulin settings

**User Story:** As a user, I want one place to type my dosing numbers, so that the calculation uses what I and my clinic have agreed.

**Acceptance Criteria:**

1. <a name="10.1"></a>The Insulin screen in Settings SHALL offer: the product name for bolus and for basal; the four band ratios; the correction target and the four band sensitivities; the reduction for each activity kind and the lookback; the usual meal (14.1); the scheduled doses; and the reminder interval and repeat count.  
2. <a name="10.2"></a>A product name SHALL be 1 to 40 characters; until the user sets it, bolus SHALL be `Fiasp` and basal `Lantus`.  
3. <a name="10.3"></a>Each ratio row SHALL show its band's name and hours, the ratio in g/U, and the same ratio as units per 10 g (`= 2.0 U per 10 g`).  
4. <a name="10.4"></a>A value outside its range SHALL NOT be stored; the setting SHALL keep the value it had.  
5. <a name="10.5"></a>A change to a setting SHALL NOT change any stored event or snapshot.  

### 11. Scheduled doses

**User Story:** As a user, I want my regular doses to come up when they are due and be logged in one tap, so that I neither forget them nor type them.

**Acceptance Criteria:**

1. <a name="11.1"></a>A scheduled dose SHALL hold a local time of day to the minute, whole units from 1 to 60, a kind and an on/off switch. The user SHALL be able to add, change, switch and delete scheduled doses, up to four.  
2. <a name="11.2"></a>WHEN storage is first created, it SHALL hold two scheduled doses, 15 U basal at 07:30 and 15 U basal at 19:30, both switched off; one the user deletes SHALL NOT return.  
3. <a name="11.3"></a>A scheduled dose that is on SHALL become due at its time each day in the device's current time zone, first at the next such time after it was switched on or its time was changed, whether or not the app is running.  
4. <a name="11.4"></a>An occurrence SHALL be outstanding from its due time until it is logged or dismissed, the same schedule next comes due, or the schedule is switched off, deleted or given a new time; once it has ended it SHALL NOT become outstanding again. At most one occurrence per schedule SHALL be outstanding. An occurrence that ends without being logged SHALL write no record. An occurrence logged or dismissed before its due time (11.8 to 11.10, 11.12) SHALL never become outstanding.  
5. <a name="11.5"></a>WHEN the user chooses `Log` for an outstanding occurrence, or for the coming occurrence Home shows (11.8), the system SHALL write one insulin event with the schedule's units and kind as they then stand and the product name for that kind. The insulin event's time SHALL be the instant `Log` was chosen, never the due time; the due time SHALL be kept on the event beside it, with the link to the schedule, and SHALL enter no calculation. The occurrence SHALL then be logged. `Log` for any other occurrence SHALL write nothing.  
6. <a name="11.6"></a>WHEN the user chooses `Adjust` for an outstanding occurrence, or for the coming occurrence Home shows (11.8), the system SHALL open the insulin sheet for that scheduled dose (8.1, 8.2); saving an insulin dose from that sheet SHALL log the occurrence and link the insulin dose as in 11.5, with the time the sheet holds as the insulin dose's time.  
7. <a name="11.7"></a>IF the write behind `Log` or `Adjust` fails, THEN the occurrence SHALL stay as it was: outstanding, or still to come.  
8. <a name="11.8"></a>Home SHALL show at most one scheduled dose: the occurrence that came due most recently (11.3), of any schedule that is on, while it is outstanding; otherwise the next occurrence of a schedule that is on, where it comes due within 2 hours and is not logged or dismissed. Home SHALL show it as a card naming its units, kind and due time, with a control labelled with what it writes (`Log 15 U basal`), `Adjust`, a control that dismisses it, and a control that opens the scheduled doses in Settings. The card SHALL also give the time since the latest insulin dose of that kind, in whole hours (`last basal 16 h ago`), or nothing where there is none within 72 hours.  
9. <a name="11.9"></a>WHEN an insulin dose is saved any other way, and a scheduled dose that is on has the same kind, whatever the units, and the insulin dose's time lies from 60 minutes before an occurrence's due time until that occurrence ends, the system SHALL log that occurrence and link the insulin dose as in 11.5, without asking. WHERE occurrences of several schedules qualify, it SHALL be the one whose due time is nearest the insulin dose's time.  
10. <a name="11.10"></a>WHEN an insulin dose is saved any other way, and it logs nothing under 11.9, and its time lies more than 60 minutes and no more than 6 hours before the next due time of a scheduled dose of the same kind that is on, the system SHALL ask once whether it replaces that scheduled dose, naming it (`Is this your 19:30 basal?`), with `Yes` and `No`. `Yes` SHALL log that occurrence and link the insulin dose as in 11.5; `No`, or leaving the question unanswered, SHALL change nothing and the occurrence SHALL come due as usual.  
11. <a name="11.11"></a>An insulin dose SHALL log at most one occurrence. Changing or deleting an insulin dose afterwards SHALL NOT make its occurrence outstanding again.  
12. <a name="11.12"></a>WHEN the user dismisses the scheduled dose Home shows, that occurrence SHALL end (11.4) and the system SHALL write no record.  

### 12. Reminders

**User Story:** As a user, I want a notification when a scheduled dose is due, with the log action on it, so that I can record it without opening the app.

**Acceptance Criteria:**

1. <a name="12.1"></a>WHEN an occurrence becomes due, the system SHALL deliver a local notification naming its units and kind (`15 U basal`) and carrying nothing else. An occurrence logged or dismissed before its due time SHALL deliver none.  
2. <a name="12.2"></a>WHILE the occurrence is outstanding, the notification SHALL repeat at the reminder interval until the repeat count is reached. The interval SHALL be from 5 to 240 minutes in steps of 5, 30 until the user sets it; the repeat count SHALL be from 0 to 12, 4 until the user sets it; both apply to every schedule.  
3. <a name="12.3"></a>WHEN an occurrence stops being outstanding, the system SHALL deliver no further notification for it and SHALL remove those already delivered.  
4. <a name="12.4"></a>The notification SHALL offer `Log`, which acts as 11.5 without opening the app, and `Adjust`, which opens the app as 11.6 ([platform 6.7](../platform/requirements.md#6.7), [platform 6.10](../platform/requirements.md#6.10)); tapping the notification itself SHALL open Home.  
5. <a name="12.5"></a>IF the write behind a notification's `Log` fails, THEN the remaining reminders for that occurrence SHALL still be delivered.  
6. <a name="12.6"></a>Reminders SHALL be delivered with the app not running, for at least `min(7, ⌊64 ÷ (schedules on × (repeat count + 1))⌋)` days after the app was last opened.  
7. <a name="12.7"></a>Notifications SHALL be time-sensitive local notifications, so that one is delivered through a Focus that allows them; none SHALL be critical, and none SHALL be sent from off the device.  
8. <a name="12.8"></a>Notification permission SHALL be requested when a scheduled dose is first switched on ([platform 3.4](../platform/requirements.md#3.4)).  
9. <a name="12.9"></a>WHILE notification permission is denied, scheduled doses SHALL still come due and show on Home (11.8), and the denied state ([platform 3.6](../platform/requirements.md#3.6)) SHALL show beside the scheduled doses in Settings.  

### 13. Deletion

**User Story:** As a user, I want a deleted record to take the dosing data that holds it, so that nothing about it is left behind.

**Acceptance Criteria:**

1. <a name="13.1"></a>WHEN an insulin dose is deleted ([records 10.8](../records/requirements.md#10.8)), the system SHALL remove its snapshot, every other snapshot that names it, whole, and its link to a scheduled-dose occurrence, and SHALL change nothing else: the insulin doses those other snapshots belonged to SHALL stay.  
2. <a name="13.2"></a>The occurrence a deleted insulin dose had logged SHALL stay ended (11.4): no card and no reminder SHALL return.  
3. <a name="13.3"></a>WHEN a scheduled dose is deleted, the system SHALL end its outstanding occurrence (11.4, 12.3); the insulin doses logged from it SHALL stay, each keeping the due time it was logged against.  
4. <a name="13.4"></a>WHEN a meal, intake, glucose reading or activity is deleted ([records 10.8](../records/requirements.md#10.8)), the system SHALL remove every snapshot that names it, whole, and SHALL change nothing else: the insulin dose the snapshot belonged to SHALL stay, with its units, time and link to a scheduled-dose occurrence, and so SHALL every other record the snapshot named.  

### 14. Assumed usual meal

**User Story:** As a user, I want a meal I regularly eat and sometimes forget to record to be assumed, and shown as assumed, so that the bolus I took for it is not counted against my next suggested dose.

**Acceptance Criteria:**

1. <a name="14.1"></a>Insulin settings SHALL offer one usual meal: a local time window with a start and an end to the minute, and a carbohydrate amount in whole grams from 1 to 999. It SHALL be off until the user sets all three, and the user SHALL be able to clear it.  
2. <a name="14.2"></a>WHILE the usual meal is set, a bolus insulin dose whose time lies within the window, with no stored meal or intake within 45 minutes of it either side and, where there is a subject, not within 45 minutes of the subject's time, SHALL be treated as covering the usual meal: the usual meal's grams are counted as an intake at that bolus's time (5.5).  
3. <a name="14.3"></a>The assumption SHALL create no event, SHALL add no meal coverage and no carbohydrate to any total, and SHALL appear nowhere as a record ([product rule 12](../README.md#product-rules)).  
4. <a name="14.4"></a>Every suggested dose the assumption changed SHALL say so in its working (7.10), and a snapshot taken from it SHALL hold it (9.2).  
5. <a name="14.5"></a>WHEN a meal or intake is later recorded within 45 minutes of that bolus, the assumption SHALL no longer apply to it.  

### 15. Low with no carbohydrate recorded

**User Story:** As a user, I want to be asked afterwards what I had for a low, so that carbohydrate I was in no state to record at the time still reaches my history and the next suggested dose.

A **low** is a run of readings, of either provenance, below the target range's lower bound ([glucose 9.1](../glucose/requirements.md#9.1)); readings below the bound less than 60 minutes apart belong to one low. Its time is that of its first reading.

**Acceptance Criteria:**

1. <a name="15.1"></a>A low SHALL be unanswered WHILE no meal, and no intake with carbohydrate above 0 g, has a time from the low's time until 30 minutes after its last reading, and the user has not dismissed it (15.4).  
2. <a name="15.2"></a>WHILE a low is unanswered, and from 30 minutes to 24 hours after its time, Home SHALL show one line naming it (`low at 04:10 · add what you had`), below any scheduled-dose card (11.8). Home SHALL show at most one such line, for the latest low that began at least 30 minutes ago; an earlier low SHALL NOT be shown once a later one has taken its place, whether or not the later one is answered or dismissed.  
3. <a name="15.3"></a>WHEN the line is tapped, the system SHALL open the entry sheet in carbohydrate mode with its time set to the low's time, which the user MAY change ([records 2.2](../records/requirements.md#2.2)) and at which a preset tapped there is stored ([records 4.3](../records/requirements.md#4.3)); an intake saved from it is an ordinary intake and enters net insulin on board from its own time (5.4).  
4. <a name="15.4"></a>The line SHALL carry a second control, `noeat`, which dismisses it. The system SHALL keep that choice as one small record of its own, not an event: the value `noeat` with the time of the low's first reading. A low SHALL count as dismissed WHILE such a record's time lies from the low's time to its last reading, so the choice holds if the target range is changed. The record SHALL be shown nowhere, SHALL be in the export archive ([records 12.1](../records/requirements.md#12.1)), and SHALL be removed when the reading at its time is deleted, singly or in bulk ([records 10.8](../records/requirements.md#10.8)).  
5. <a name="15.5"></a>The line SHALL deliver no notification, sound or haptic, and SHALL carry no other copy.  
6. <a name="15.6"></a>The line SHALL follow the stored readings and records ([records 1.4](../records/requirements.md#1.4)): it SHALL go when the low is answered or its readings are deleted, with no action from the user.  
