# Dosing — Requirements

## Introduction

Dosing turns a carbohydrate total into a dose readout by fixed arithmetic over the user's own settings and recorded events, and shows that arithmetic on tap. It also owns the value the insulin sheet opens with, the insulin settings, and scheduled doses with their reminders. The readout is a calculation the user can check; a person always decides and records the insulin dose.

## Non-Goals

- Recording or delivering an insulin dose without the user's action.
- Fitting, learning or adjusting any dosing parameter on the device, and importing parameters; the user types them in Settings.
- Alerts, warnings, gates or refusals driven by glucose, insulin on board or a dose readout.
- Advice, ranges, confidence figures or scoring of a dose readout against its outcome.
- Fat and protein dosing, split or delayed doses, and reminders for anything other than a scheduled dose.
- An assumed usual meal standing in for food that was not recorded.
- Configurable band hours, a configurable insulin curve, half-unit doses, and insulin on board from basal insulin doses.
- Skipping a scheduled dose, asking why one was missed, a history of missed doses, and adherence figures.
- A dose readout on Records rows, Graph rows, preset rows, Home or the widgets; Home's scheduled-dose card is not a readout.
- The insulin sheet's fields and ranges ([records 5.1](../records/requirements.md#5.1)), its save control ([records 5.3](../records/requirements.md#5.3)) and editing ([records 8.1](../records/requirements.md#8.1)).
- Which reading is the current glucose at an instant, and the target range ([glucose](../glucose/)).
- A meal's carbohydrate total, confidence tier and markers ([estimation](../estimation/)).
- Where Home places the scheduled-dose card ([glucose](../glucose/)).

## Requirements

### 1. Dose calculation

**User Story:** As a user, I want the dose for a carbohydrate total worked out the same way every time from my own numbers, so that I can trust and check it.

The **dose readout** is the calculated figure; an **insulin dose** is a recorded insulin event. The **subject** is the meal or intake whose carbohydrate total the readout is for. The **reference instant** is the present moment on the meal review and on a new carbohydrate entry, and the record's own time on meal detail and when an intake is opened for editing.

**Acceptance Criteria:**

1. <a name="1.1"></a>The dose readout SHALL be computed from five terms, each rounded to one decimal place of a unit, half away from zero, before it is used: meal coverage (2.3); the activity reduction (3.2); the glucose correction (4.2); the subtotal, which is meal coverage less the activity reduction plus the glucose correction, or 0 U if that is negative; and insulin on board (5.5), limited to the subtotal.  
2. <a name="1.2"></a>The dose readout SHALL be the subtotal less the limited insulin on board, rounded once to whole units, half away from zero (`3.5` gives 4 U, `0.4` gives 0 U).  
3. <a name="1.3"></a>WHERE the subject's carbohydrate total is absent, the system SHALL produce no dose readout; [estimation](../estimation/) defines when a meal's total is absent.  
4. <a name="1.4"></a>IF an input to the activity reduction, the glucose correction or insulin on board is absent, THEN that term SHALL be 0 U and the remaining terms SHALL still be computed.  
5. <a name="1.5"></a>The same subject, reference instant, recorded events and settings SHALL always give the same dose readout.  
6. <a name="1.6"></a>The calculation SHALL use only records and settings on the device and SHALL give its result with no network connection.  
7. <a name="1.7"></a>Every dose readout shown SHALL be computed from the events and settings as they stand when it is shown; computing one SHALL write nothing.  

### 2. Bands and ratios

**User Story:** As a user, I want a carbohydrate ratio for each part of the day, so that the dose readout reflects how my insulin need changes through it.

**Acceptance Criteria:**

1. <a name="2.1"></a>The day SHALL be divided into four bands by the local hour of the device's current time zone: overnight 00:00 up to 06:00, breakfast 06:00 up to 11:00, lunch 11:00 up to 16:00 and dinner 16:00 up to 24:00. A boundary hour belongs to the band it starts.  
2. <a name="2.2"></a>The band SHALL be that of the subject's time.  
3. <a name="2.3"></a>Meal coverage SHALL be the subject's carbohydrate total in grams divided by the band's ratio in g/U.  
4. <a name="2.4"></a>Each band SHALL have one ratio from 1.0 to 60.0 g/U to one decimal place; until the user sets it, it SHALL be 10.0 g/U for overnight, lunch and dinner and 5.0 g/U for breakfast.  

### 3. Activity reduction

**User Story:** As a user, I want recent exercise to lower the meal coverage by an amount I chose, so that I do not have to remember to subtract it.

**Acceptance Criteria:**

1. <a name="3.1"></a>Each activity kind of [records 7.1](../records/requirements.md#7.1) SHALL have a reduction from 0 to 100 per cent in whole per cent, 0 until the user sets it.  
2. <a name="3.2"></a>The activity reduction SHALL be meal coverage multiplied by the greatest reduction among the kinds of the activities whose time ([records 7.4](../records/requirements.md#7.4)) lies within the lookback before the reference instant, the instant itself included; it SHALL be applied once, however many activities there are.  
3. <a name="3.3"></a>The lookback SHALL be a whole number of hours from 1 to 72, 36 until the user sets it.  

### 4. Glucose correction

**User Story:** As a user, I want the dose readout adjusted for where my glucose is, so that a high or low reading is accounted for.

**Acceptance Criteria:**

1. <a name="4.1"></a>The reading used SHALL be the current glucose at the reference instant, as [glucose](../glucose/) defines it for any instant, provided its time is no more than 30 minutes before that instant.  
2. <a name="4.2"></a>The glucose correction SHALL be the reading less the correction target, divided by the sensitivity; it MAY be negative.  
3. <a name="4.3"></a>The correction target SHALL be one value from 4.0 to 10.0 mmol/L and the sensitivity from 0.1 to 20.0 mmol/L per U, each to one decimal place; each SHALL be absent until the user sets it, and the user SHALL be able to clear it.  
4. <a name="4.4"></a>WHERE the correction target, the sensitivity or a reading meeting 4.1 is absent, the glucose correction is absent (1.4).  

### 5. Insulin on board

**User Story:** As a user, I want insulin I have already taken counted against the dose readout, so that corrections do not stack.

**Acceptance Criteria:**

1. <a name="5.1"></a>The fraction of a bolus insulin dose remaining `t` minutes after its time SHALL be 1 for `t ≤ 0`, 0 for `t ≥ 360`, and otherwise `1 − S(1 − a)((t² ÷ (τ · 360 · (1 − a)) − t ÷ τ − 1) · e^(−t ÷ τ) + 1)`, where the peak is 75 minutes, the duration is 360 minutes, `τ = 75(1 − 75 ÷ 360) ÷ (1 − 2 · 75 ÷ 360)`, `a = 2τ ÷ 360` and `S = 1 ÷ (1 − a + (1 + a) · e^(−360 ÷ τ))`.  
2. <a name="5.2"></a>The fraction remaining SHALL be 0.930 at 30 minutes, 0.694 at 75, 0.450 at 120, 0.208 at 180, 0.073 at 240 and 0.014 at 300, each within 0.001.  
3. <a name="5.3"></a>A bolus insulin dose SHALL count only if its time is at or before the reference instant and less than 360 minutes before it; basal insulin doses SHALL NOT count.  
4. <a name="5.4"></a>A bolus insulin dose whose time is within 45 minutes, either side and inclusive, of the time of any stored meal or intake other than the subject SHALL NOT count.  
5. <a name="5.5"></a>Insulin on board SHALL be the sum, over the insulin doses that count, of units multiplied by fraction remaining at the reference instant.  

### 6. Dose readout

**User Story:** As a user, I want the dose beside the carbohydrate figure without asking for it, so that the number I need is already there.

**Acceptance Criteria:**

1. <a name="6.1"></a>Meal review, meal detail and the carbohydrate amount form SHALL show the dose readout for the carbohydrate total they show, as whole units (`4 U`, and `0 U` when it is zero), with no action from the user; no other surface SHALL show one.  
2. <a name="6.2"></a>WHERE there is no dose readout (1.3), none SHALL be shown.  
3. <a name="6.3"></a>The readout SHALL be one pill, the dose pill of [meal-review.md](../platform/visual/pages/meal-review.md), the same element on all three surfaces. WHERE the subject is an estimated meal with a confidence tier ([estimation](../estimation/)), the pill SHALL be tinted by that tier; otherwise it SHALL be neutral.  
4. <a name="6.4"></a>The readout SHALL carry only the units and its symbol: no verb, range, advice or tier name. It SHALL NOT be drawn larger than the carbohydrate figure.  
5. <a name="6.5"></a>On meal detail the readout SHALL be labelled `suggested`, followed by `given N U` WHERE one or more bolus insulin doses have a time within 45 minutes, either side and inclusive, of the meal's time; N is their sum.  
6. <a name="6.6"></a>WHILE a readout is showing, a change to its carbohydrate total, to a recorded event or to an insulin setting SHALL be reflected in it within 300 ms on the reference device with 200,000 events stored.  
7. <a name="6.7"></a>WHEN the readout is tapped, the system SHALL show its working (section 7); the tap SHALL write nothing.  

### 7. Working

**User Story:** As a user, I want to see the arithmetic behind a dose readout, so that I can check each number that went into it.

**Acceptance Criteria:**

1. <a name="7.1"></a>The working SHALL show, each on its own line and each to one decimal place: meal coverage with its grams, band and ratio; every further term that is not zero; the result before rounding; and the rounding step. The lines SHALL sum exactly to the result (`12.0 − 1.4 = 10.6 → 11 U`).  
2. <a name="7.2"></a>A ratio the user has not set SHALL be marked `default`.  
3. <a name="7.3"></a>The glucose correction line SHALL show the reading, its time and its provenance, `cgm` or `bgl`, with the correction target and the sensitivity.  
4. <a name="7.4"></a>The activity reduction line SHALL show the percentage and the kind and time of each activity in the lookback whose kind has that percentage.  
5. <a name="7.5"></a>WHERE the subtotal was raised to 0 U, or insulin on board was limited to the subtotal, the working SHALL show the amount removed.  
6. <a name="7.6"></a>The working SHALL name each absent input: `no target`, `no sensitivity`, `no reading in 30 min`.  
7. <a name="7.7"></a>For a meal, the working SHALL show the name of the meal's confidence tier, where it has one, and the meal's markers, as [estimation](../estimation/) defines them.  
8. <a name="7.8"></a>WHERE the dose readout exceeds 60 U, the working SHALL show the exact figure.  
9. <a name="7.9"></a>The working SHALL state arithmetic and its inputs only, with no advice.  

### 8. Insulin sheet opening value

**User Story:** As a user, I want the insulin sheet to open on the amount I am most likely to record, and to say where that number came from, so that most insulin doses are saved in one tap.

**Acceptance Criteria:**

1. <a name="8.1"></a>The insulin mode SHALL open with the kind bolus, or with the schedule's kind when opened by `Adjust` (11.6).  
2. <a name="8.2"></a>For a new insulin dose, the opening value SHALL be the first source in the table below that applies to the kind showing, and the line beneath the value SHALL name that source.  
3. <a name="8.3"></a>The carbohydrate source SHALL apply only to bolus and only WHILE the most recently recorded meal or intake was recorded no more than 45 minutes ago, no bolus insulin dose has been saved since, and its dose readout, computed as the sheet opens with the present moment as reference instant, is 1 U or more. Recorded means stored by `Record` on the meal review or by saving a new intake. A readout above 60 U SHALL give 60.  
4. <a name="8.4"></a>WHEN the user switches kind before changing the value, the value and source SHALL be chosen again for the new kind; once the user has changed the value, the source line SHALL read `U` and a switch of kind SHALL keep the value.  
5. <a name="8.5"></a>WHEN the sheet opens on a stored insulin dose for editing, it SHALL name no source.  
6. <a name="8.6"></a>WHEN a meal has been written by `Record` on the meal review, or a new intake by saving the amount form or tapping a preset, and its dose readout is 1 U or more, the system SHALL open the insulin sheet for a new bolus as that surface closes, with the carbohydrate source's value (8.3); dismissing the sheet SHALL write nothing, and the opening value SHALL stay available under 8.3. Editing a stored intake SHALL NOT open it.  

| Order | Source | Value | Source line |
| --- | --- | --- | --- |
| 1 | Opened by `Adjust`, for the schedule's kind | The schedule's units | `scheduled basal` or `scheduled bolus` |
| 2 | Carbohydrate (8.3) | That subject's dose readout | `from 60 g at 5 g/U`, followed by the meal's markers that the working shows (7.7) |
| 3 | A stored insulin dose of that kind exists | The units of the one with the latest time | `last bolus` or `last basal` |
| 4 | Otherwise | 10 U | `U` |

### 9. Calculation snapshot

**User Story:** As a user, I want an insulin dose I recorded from a calculation to keep that calculation, so that I can later see what it was based on.

**Acceptance Criteria:**

1. <a name="9.1"></a>WHEN a new bolus insulin dose is saved from a sheet whose opening value came from the carbohydrate source, whatever units were saved, the system SHALL store with it the calculation as it stood when the sheet opened.  
2. <a name="9.2"></a>The snapshot SHALL hold: the version of the calculation rule; the subject's identity, time and carbohydrate total; the reference instant; the band, its ratio and whether the ratio was a default; the glucose reading with its time and provenance (`cgm` or `bgl`); the correction target and sensitivity; the activity reduction percentage, the lookback and the identities of the activities behind it; insulin on board before it was limited; every term; each absent input; the result before rounding; and the whole-unit dose readout.  
3. <a name="9.3"></a>A basal insulin dose, and an insulin dose saved from any other source, SHALL have no snapshot.  
4. <a name="9.4"></a>A snapshot SHALL NOT change once stored: editing its insulin dose ([records 8.1](../records/requirements.md#8.1)), and changing or deleting the meal, intake, glucose reading or activities it names, SHALL leave it as it is.  
5. <a name="9.5"></a>Editing a stored insulin dose SHALL create no snapshot and SHALL leave its link to a scheduled-dose occurrence (11.5) as it is.  
6. <a name="9.6"></a>A version of the calculation rule SHALL identify one set of the rules in sections 1 to 5; two builds whose rules differ SHALL write different versions.  

### 10. Insulin settings

**User Story:** As a user, I want one place to type my dosing numbers, so that the calculation uses what I and my clinic have agreed.

**Acceptance Criteria:**

1. <a name="10.1"></a>The Insulin screen in Settings SHALL offer: the product name for bolus and for basal; the four band ratios; the correction target and sensitivity; the reduction for each activity kind and the lookback; the scheduled doses; and the reminder interval and repeat count.  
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
4. <a name="11.4"></a>An occurrence SHALL be outstanding from its due time until it is logged, the same schedule next comes due, or the schedule is switched off, deleted or given a new time; once it has ended it SHALL NOT become outstanding again. At most one occurrence per schedule SHALL be outstanding. An occurrence that ends without being logged SHALL write no record.  
5. <a name="11.5"></a>WHEN the user chooses `Log` for an outstanding occurrence, the system SHALL write one insulin event with the schedule's units and kind as they then stand and the product name for that kind, at that instant, linked to the occurrence's schedule and due time, and the occurrence SHALL be logged. `Log` for an occurrence that is not outstanding SHALL write nothing.  
6. <a name="11.6"></a>WHEN the user chooses `Adjust` for an outstanding occurrence, the system SHALL open the insulin sheet for that scheduled dose (8.1, 8.2); saving an insulin dose from that sheet SHALL log the occurrence and link the insulin dose as in 11.5.  
7. <a name="11.7"></a>IF the write behind `Log` or `Adjust` fails, THEN the occurrence SHALL stay outstanding.  
8. <a name="11.8"></a>WHILE an occurrence is outstanding, Home SHALL show a card naming its units, kind and due time, with a control labelled with what it writes (`Log 15 U basal`), `Adjust`, and a control that opens the scheduled doses in Settings. With several outstanding, Home SHALL show one card each, earliest due first.  
9. <a name="11.9"></a>An insulin dose recorded any other way SHALL NOT log an occurrence.  

### 12. Reminders

**User Story:** As a user, I want a notification when a scheduled dose is due, with the log action on it, so that I can record it without opening the app.

**Acceptance Criteria:**

1. <a name="12.1"></a>WHEN an occurrence becomes due, the system SHALL deliver a local notification naming its units and kind (`15 U basal`) and carrying nothing else.  
2. <a name="12.2"></a>WHILE the occurrence is outstanding, the notification SHALL repeat at the reminder interval until the repeat count is reached. The interval SHALL be from 5 to 240 minutes in steps of 5, 30 until the user sets it; the repeat count SHALL be from 0 to 12, 4 until the user sets it; both apply to every schedule.  
3. <a name="12.3"></a>WHEN an occurrence stops being outstanding, the system SHALL deliver no further notification for it and SHALL remove those already delivered.  
4. <a name="12.4"></a>The notification SHALL offer `Log`, which acts as 11.5 without opening the app, and `Adjust`, which opens the app as 11.6 ([platform 6.12](../platform/requirements.md#6.12)); tapping the notification itself SHALL open Home.  
5. <a name="12.5"></a>IF the write behind a notification's `Log` fails, THEN the remaining reminders for that occurrence SHALL still be delivered.  
6. <a name="12.6"></a>Reminders SHALL be delivered with the app not running, for at least `min(7, ⌊64 ÷ (schedules on × (repeat count + 1))⌋)` days after the app was last opened.  
7. <a name="12.7"></a>Notifications SHALL be ordinary local notifications: none SHALL be time-sensitive or critical, and none SHALL be sent from off the device.  
8. <a name="12.8"></a>Notification permission SHALL be requested when a scheduled dose is first switched on ([platform 3.4](../platform/requirements.md#3.4)).  
9. <a name="12.9"></a>WHILE notification permission is denied, scheduled doses SHALL still come due and show on Home (11.8), and the denied state ([platform 3.6](../platform/requirements.md#3.6)) SHALL show beside the scheduled doses in Settings.  

### 13. Deletion

**User Story:** As a user, I want a deleted insulin dose to take its dosing data with it, so that nothing about it is left behind.

**Acceptance Criteria:**

1. <a name="13.1"></a>WHEN an insulin dose is deleted ([records 10.8](../records/requirements.md#10.8)), the system SHALL remove its snapshot and its link to a scheduled-dose occurrence, and nothing else.  
2. <a name="13.2"></a>The occurrence a deleted insulin dose had logged SHALL stay ended (11.4): no card and no reminder SHALL return.  
3. <a name="13.3"></a>WHEN a scheduled dose is deleted, the system SHALL end its outstanding occurrence (11.4, 12.3); the insulin doses logged from it SHALL stay, each keeping the due time it was logged against.  
