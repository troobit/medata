# Decision Log: Glucose

## Quick Decisions

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| Q1 | 2026-12-04 | A `cgm` reading keeps the time it was taken; the minute it belongs to decides only whether it is stored | No reading is dated in the future, and age is counted from one time |
| Q2 | 2026-12-04 | The first `cgm` reading delivered for a mark is kept, whichever source it came from | No source ranking to maintain; a stored value never changes |
| Q3 | 2026-12-06 | Every reading the sensor gives is stored, one a minute; duplicates are matched per minute. Current glucose, the trend, the Graph and the widgets use all of them | Fast rises and falls after a meal or dose are lost at one reading in five, and nothing that could improve later analysis is discarded. The records size bounds are set for it ([records](../records/decision_log.md) Q15) |
| Q4 | 2026-12-04 | A refused reading that differs by more than 0.3 mmol/L marks the stored reading as disputed; the count is of stored readings | The count then falls when those readings are deleted, so nothing outlives them |
| Q5 | 2026-12-05 | Readings are not imported from Libre screenshots | User decision: LibreLinkUp's history and the sensor's own stored readings cover recent gaps with far less code. What is given up is history older than those two hold, which no other route brings in |
| Q6 | 2026-12-04 | After a rate-limit signal LibreLinkUp is fetched at most every 15 minutes until the user reconnects | The vendor bans accounts that poll too often; the user decides when to return to 5 minutes |
| Q7 | 2026-12-06 | The user selects the `cgm` connection, `Sensor` or `LibreLinkUp`; only the selected one reads, both stay set up, and the app never switches by itself. A LibreLinkUp fetch stores the history the account returns | The user can see when a connection has failed and choose the other; automatic fallback is complexity that hides what is happening. LibreLinkUp is known to work and is the fallback while the direct connection is proven; its history fills recent gaps |
| Q8 | 2026-12-04 | A LibreLinkUp account following none or several people cannot be connected | One user; picking the wrong person's readings must not be possible |
| Q9 | 2026-12-04 | Home's buttons are `Carbs`, `Insulin`, `Glucose` and `Activity` | The names of the entry sheet's modes, so a button and the sheet it opens say the same thing |
| Q10 | 2026-12-04 | Home and every widget show current glucose the same way: value, age, `cgm` or `bgl`, and the trend arrow when a trend exists, however old the reading is | One presentation to learn; the age says how old the reading is, so nothing is hidden or restyled |
| Q11 | 2026-12-07 | The target range is set by the user in Glucose settings (lower 3.0 to 6.0, upper 6.1 to 15.0 mmol/L; 3.9 to 10.0 by default). It is the band the Graph shades, and it gives every reading a status: low below it, high above it, in range otherwise. The current glucose value on Home and the widgets, and the value on each glucose row in Records, is drawn red for low, green for in range and amber for high wherever the surface has colour; status adds no glyph, label or alert | The user's own target differs from the consensus default. Colour lets a glance say where the reading sits without reading the number against the range; Lock Screen and tinted widgets have no colour to give, so they show the value alone |
| Q12 | 2026-12-04 | A `bgl` reading stores no comparison with a nearby `cgm` reading | Nothing shows it, and it can be worked out from the stored readings at any time |
| Q13 | 2026-12-04 | Trend thresholds are 0.056, 0.111 and 0.166 mmol/L per minute over a 30-minute window | Carried over as the constants in force |
| Q14 | 2026-12-04 | After a break, the readings the sensor still holds for the break are stored | Time out of range should not leave a hole the sensor can fill |
| Q15 | 2026-12-04 | The hold window is 5 to 30 minutes in steps of 5, 15 by default | A held `bgl` reading is then never older than the 30 minutes dosing accepts |
| Q16 | 2026-12-07 | A widget may read the LibreLinkUp credentials and fetch readings itself, within the app's request limits, storing what it fetches as the app does; it shows only stored readings | User decision: the widget is the surface looked at most, and it should not go stale because the app has not been given background time. Storing what it fetches keeps it in agreement with Home |
| Q17 | 2026-12-04 | A reading timed later than an instant is not current at that instant | One rule for now and for a past instant; only a clock difference can date a reading ahead, and it becomes current when its time arrives |
| Q18 | 2026-12-04 | `No signal` appears after 3 minutes without a reading from the sensor | Two missed one-minute readings plus margin |
| Q19 | 2026-12-06 | Time in range is not shown on Home, the Graph, Records or the widgets, and no screen for it is specified. If one is added it sits in a sub-menu with other figures, not on a main surface | It is the clinical driver for the app, but the main surfaces show readings, their status colour and the target band only. Every `cgm` reading and the target range are stored, so the figure can be worked out at any time and nothing is lost by not showing it now |
| Q20 | 2026-12-06 | Only the current target range is stored; no history of earlier ranges is kept | The range is expected to change rarely if at all, so a figure worked out for a past period uses the range as it stands now |
| Q21 | 2026-12-11 | A button on a widget showing only the refresh symbol, or the whole widget where there is no room for one, refreshes it in place; on the Lock Screen it acts once the phone is unlocked; the Home Screen widget also carries `Carbs`, `Insulin` and `Capture` buttons; the app asks for a widget refresh on every stored reading | The system rations widget refreshes (40 to 70 a day by Apple's documentation) but does not count one made by a button on the widget, so a tap always gives the latest stored reading with no server, audio session or Live Activity. A reading is shown however old it is, with its age: an old value says the source has been broken that long, and no layout hides or blanks it. Apple's documentation states that a widget's button does nothing on a locked phone until the person unlocks it; with Face ID that is usually one glance, so the user keeps the control (D4). Whether each Lock Screen layout can carry a button at all is checked on the phone; where one cannot, its tap opens the Graph (11.6) |
| Q22 | 2026-12-20 | The `cgm` connection is LibreLinkUp until the user chooses | No requirement sets a first value; LibreLinkUp is the working connection until the sensor's decoder exists (design, Sensor). Every source is not connected at first use, so the value has no effect until one is set up |
| Q23 | 2026-12-20 | A delivery from LibreLinkUp or the sensor that carries no reading leaves the exemption of 7.2, and the delivered-through time, for the next delivery that carries one | An empty fetch right after connecting delivered nothing, so the readings the exemption exists to let back in would otherwise be dropped by the next fetch |
| Q24 | 2026-12-20 | Pairing a sensor while LibreLinkUp is the `cgm` connection stores the pairing and does not connect; the sensor connects when the user selects it | 5.8: the connection not selected reads nothing, and a connected sensor would be read |
| Q25 | 2026-12-20 | The app drains from the widget-fetched file only the points timed after `cgm_delivered_through` | The app does not clear the file (the widgets are its writer), so a drained point is read again at every app open; delivering it again stores nothing but would spend the exemption of 7.2 after a change of `cgm` connection, and the fetch that follows would lose the history the exemption is for |
| Q26 | 2026-12-20 | With LibreLinkUp connected and no session stored, the source shows `signInRejected` and fetches nothing until the user connects again | A rejected sign-in deletes the session, so its absence is what keeps the rejection across a relaunch; signing in again by itself would repeat a sign-in LibreLinkUp has rejected |
| Q27 | 2026-12-20 | The log names a read or fetch set going by a launch, a change of `cgm` connection or connecting a source as `launch`, `select` and `connect`, besides the triggers task 19 lists | Each of these reaches the same start of a source as an app open. Named as an app open, the first read of a launch for a background wake, which takes the new samples, would hide the wake the phone checks for 4.2 and 5.3 count |
| Q28 | 2026-12-20 | An ingest logs its source and duration on one line and its stored, refused and disputed counts on a line each | `LogField` has no labelled count, and three `count=` fields on one line cannot be told apart. Two `code=` fields may share a line, because a trigger and a result never take the same value |

## Decision 1: A deleted reading is not stored again by a background source

**Date**: 2026-12-04
**Status**: accepted

### Context

LibreLinkUp returns about twelve hours of history on every fetch, and the sensor holds its recent history. A `cgm` reading the user deletes inside that window would be delivered again minutes later and stored as new, which contradicts deletion being final. Remembering which readings were deleted would stop it, but that memory is itself something kept from a deleted record.

### Decision

LibreLinkUp and the sensor only extend the history forward: a reading is stored only when its time is later than the latest reading time either had delivered before the delivery in hand. The first delivery after the user connects LibreLinkUp or pairs a sensor is exempt. Apple Health delivers each sample once. Nothing is kept about a deleted reading.

### Rationale

The rule needs one remembered time, which describes the sources and not any deleted record, so product rule 15 holds in full. A deleted reading can return only by something the user does: reconnecting a source.

### Alternatives Considered

- **Accept that a deleted reading may come back**: no rule at all - Rejected because delete would not mean gone for the most recent twelve hours.
- **Keep a list of deleted marks**: exact, and gaps could still be filled from any source - Rejected because the list is a trace of deleted records, which product rule 15 and the export ([records 12.4](../records/requirements.md#12.4)) forbid.

### Consequences

**Positive:**

- Deletion of a `cgm` reading is final with nothing retained.
- One rule covers both background sources.

**Negative:**

- A reading older than the latest already delivered is never stored in the background, so a gap that a source could fill late stays empty unless it arrives in the same delivery as newer readings, or the user reconnects.
- A deleted reading that Apple Health has not yet delivered from a `cgm` writer can still arrive once from there.

---

## Decision 2: Medata reads the sensor itself and may take it over

**Date**: 2026-12-04
**Status**: accepted

### Context

Glucose values are read directly from the FreeStyle Libre 3+ ([specs decision Q3](../decision_log.md)). The sensor may accept only one app reading its values. Abbott's app, which raises the vendor's alarms and uploads to the cloud LibreLinkUp reads, is the other candidate.

### Decision

A paired sensor is a full source: Medata reads its values on the phone with no network, the vendor's app and no account. Where only one app can read the sensor, Medata reads it and Abbott's app stops receiving. LibreLinkUp is fetched only while the user has selected it as the `cgm` connection (Q7).

### Rationale

Reading the sensor removes the vendor's cloud and its request limit from the everyday path. A sensor Medata has taken over may upload nothing, so fetching LibreLinkUp alongside it would spend requests against an account that can be banned for polling, for no readings.

### Alternatives Considered

- **Sensor connection as a signal to fetch LibreLinkUp**: leaves Abbott's app in charge of the sensor - Rejected because the value would still depend on the vendor's cloud.
- **Require Abbott's app to keep receiving**: keeps the vendor's alarms - Rejected because it could rule out reading the sensor at all.
- **Fetch LibreLinkUp alongside a paired sensor**: a second copy of each reading to compare - Rejected because of the ban exposure for readings already held.

### Consequences

**Positive:**

- Readings arrive with no network and no account.
- No vendor requests are made while the sensor is paired.

**Negative:**

- The user may lose Abbott's app, and with it the vendor's alarms, for a sensor paired with Medata; Medata raises none.
- Reading depends on an undocumented protocol; when it cannot be read the source shows `Cannot read sensor` and the user selects LibreLinkUp as the `cgm` connection if they want readings meanwhile.

---
