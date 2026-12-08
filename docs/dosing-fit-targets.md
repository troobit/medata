# Dosing: what to fit from recorded data

The dose calculation starts from fixed rules and settings the user types. Each item below is something the rules simplify or leave out, to be tested and fitted against the user's own records once there are enough. None is built yet. The list exists so that the data each one needs is kept from the first day and no item is forgotten.

Sources marked `D` are in [references.md](references.md). Decisions marked `Q` are in the [dosing decision log](../specs/dosing/decision_log.md) unless another spec is named.

| What to fit | What the calculation does now | Data kept for it | Sources |
| --- | --- | --- | --- |
| How fast carbohydrate is absorbed, by meal | Carbohydrate is absorbed on the insulin curve (5.4) | Meals and intakes with grams, fat and time; readings at one a minute; snapshots | Decision 2; D2 |
| Whether a unit of insulin is worth the same with insulin already on board | Doses add together (Q38) | Net insulin on board and the reading in every snapshot; readings after each dose | D6; no source found for or against a change with insulin on board |
| Whether a unit is worth less at high glucose or after a long high | One sensitivity per band, whatever the reading (4.2) | The reading and sensitivity in every snapshot; readings before and after | D8, D9 |
| Sensitivity and ratio by time of day | Four fixed bands, typed by the user (2.4, 4.3) | Band, ratio and sensitivity in every snapshot | D10 |
| A low treated with too much, and the high that follows | Treatment carbohydrate counts like any intake; one floor at 0 U (Q35) | Intakes entered at the low's time, `noeat` choices, readings | Q35, Q36 |
| Carbohydrate eaten and not recorded, against a rise with none (early morning) | Not inferred (Q37) | Readings at one a minute; every dose, intake and `noeat` | Q37 |
| Basal taken early or late, and the basal amount itself | Basal is outside the calculation (Q34) | Each basal dose's real time, due time and time zone | Q32, Q34; records Q19 |
| Activity: how much less insulin, for how long, and by kind | A user-set percentage per kind, greatest within the lookback (3.1 to 3.4) | Activities with kind, time and minutes; the percentage and lookback in every snapshot | D5, D11 |
| A high straight after hard exercise | Reduced like any correction after activity (3.4) | As above | D11 |
| The insulin curve's peak and duration, and the delay before it acts | Peak 75, duration 360 minutes, no delay (5.1) | Every bolus with its time; readings | D1 |
| Fat and protein delaying the rise | Not in the calculation; fat is stored and shown | Fat and protein per meal and intake | `docs/agent-notes/fat-spike-evidence.md` on `research` |
| Alcohol: lower glucose overnight and the next morning, and what it means for an evening long-acting dose | Not in the calculation (Q39); the drink's carbohydrate counts as usual | Standard drinks on each intake, with its time; basal doses; readings overnight | Q39; records Q20. No source searched yet |
| Travel across time zones | Schedules follow the device's local clock (Q33); a stored record keeps the band of the zone it was written in (Q41) | The time zone on every event | Q33, Q41; records Q19 |
| Day-to-day variation, as the limit on what any fit can show | Not modelled | All of the above | D7 (about 20 per cent within one person) |

A fitted adjustment is adopted only with evidence from the records that it beats the rule it replaces, by more than the day-to-day variation of D7.
