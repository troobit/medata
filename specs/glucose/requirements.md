# Glucose — Requirements

## Introduction

Glucose brings the user's readings into the event log from Apple Health, LibreLinkUp and the FreeStyle Libre 3+ sensor read directly, storing each physical reading once. From the stored readings it derives the current glucose and its trend, and shows them on Home and in the widgets. It exists so that every other part of Medata reads one glucose history and one current value, whichever source supplied them.

## Non-Goals

- Alerts, alarms, warnings or advice of any kind about a reading; the status colour of 9.4 is not one. The Home line asking what was eaten for a low is a prompt to record and belongs to [dosing](../dosing/requirements.md#15.1).
- Correcting, smoothing or calibrating a reading; a value is stored as its source gave it.
- Sensors other than the FreeStyle Libre 3+, and more than one paired sensor at a time.
- A LibreLinkUp account that follows more than one person.
- Glucose in mg/dL, on any surface.
- Switching between the sensor and LibreLinkUp automatically, or reading from both at once.
- Reading glucose from screenshots or any other image.
- A status glyph, label or wording for a reading, and colouring the Graph's glucose line by status; status is shown by colour alone (9.4), and on the Graph by the shaded band.
- Writing anything to Apple Health, LibreLinkUp or the sensor's own record.
- Removing readings because a source later removed them or access was withdrawn.
- Totals, averages, time in range or any other statistic on Home, the Graph, Records or the widgets. Time in range is what the app exists to improve, and it can be worked out from the stored readings and the target range; no screen for it is specified.
- Hand entry of a reading, the Records timeline, the Graph and the act of deletion ([records](../records/)).
- The glucose used in a dose calculation, its age limit, and what dosing shows on Home ([dosing](../dosing/)).

## Requirements

### 1. Readings

**User Story:** As a user, I want every reading stored the same way whatever supplied it, so that my history is one series.

**Acceptance Criteria:**

1. <a name="1.1"></a>Each reading SHALL be one glucose event holding a value in mmol/L to one decimal place, the time the reading was taken, a provenance of `cgm` or `bgl`, and the source that delivered it.  
2. <a name="1.2"></a>Readings from LibreLinkUp and the sensor SHALL be `cgm`; a reading from Apple Health SHALL take the provenance set for its writer (4.5); hand entry is `bgl` ([records 6.2](../records/requirements.md#6.2)).  
3. <a name="1.3"></a>A value delivered in mg/dL SHALL be divided by 18.0182 and rounded to one decimal place once, before any comparison with stored readings.  
4. <a name="1.4"></a>Storing readings SHALL NOT remove any stored event, and SHALL NOT change one except to add the disputed mark of 2.3.  
5. <a name="1.5"></a>No surface SHALL expand or explain `cgm` or `bgl`.  

### 2. Deduplication

**User Story:** As a user, I want a reading that reaches Medata by two routes stored once, so that my history is not doubled.

**Acceptance Criteria:**

1. <a name="2.1"></a>A `cgm` reading SHALL belong to the wall-clock minute nearest its time, a reading exactly between two minutes belonging to the later; at most one `cgm` reading SHALL be stored per minute, and every reading a source delivers for a minute that holds none SHALL be stored, except as section 7 refuses.  
2. <a name="2.2"></a>WHEN a `cgm` reading is delivered for a minute that already holds one, from any source, the system SHALL keep the stored reading's value, time, provenance and source and SHALL NOT store the new one.  
3. <a name="2.3"></a>WHEN a reading refused under 2.2 differs from the stored one by more than 0.3 mmol/L, the system SHALL mark the stored reading as disputed; Glucose settings SHALL show the number of stored readings so marked.  
4. <a name="2.4"></a>A `bgl` reading SHALL be stored at its own time, whatever minute it falls in, and SHALL NOT be compared with `cgm` readings for deduplication.  
5. <a name="2.5"></a>A `bgl` reading from Apple Health SHALL be stored at most once per Apple Health sample; hand-entered readings SHALL never be deduplicated.  

### 3. Sources

**User Story:** As a user, I want to connect the sources I have and see plainly whether each is working, so that I know where my readings come from.

**Acceptance Criteria:**

1. <a name="3.1"></a>The user SHALL be able to set up Apple Health, LibreLinkUp and the sensor in any combination; every source is disconnected when the app is first used. Of LibreLinkUp and the sensor, only the one the user selects as the `cgm` connection in Glucose settings SHALL read (5.8); Apple Health reads whenever it is connected.  
2. <a name="3.2"></a>Each source SHALL show one state in Glucose settings: not connected, working, or not working with the reason; a source that is not working SHALL NOT show as connected with no readings.  
3. <a name="3.3"></a>IF a source's response or data is not in a form Medata recognises, THEN the system SHALL store nothing from it and SHALL show that source as not working with that reason.  
4. <a name="3.4"></a>WHEN the user disconnects a source, the system SHALL stop reading from it, SHALL remove any credentials or pairing held for it, and SHALL keep every reading it delivered.  
5. <a name="3.5"></a>A failure of one source SHALL NOT stop or delay another.  

### 4. Apple Health

**User Story:** As a user, I want glucose that other apps and meters write to Apple Health to appear in Medata, so that I do not enter it twice.

**Acceptance Criteria:**

1. <a name="4.1"></a>WHEN the user connects Apple Health, the system SHALL request read access to glucose ([platform 3.4](../platform/requirements.md#3.4)) and SHALL store the samples of the previous 90 days that are not already stored.  
2. <a name="4.2"></a>WHILE connected, the system SHALL store every sample added to Apple Health since it last read, in the background when the system delivers it and at every app open, and SHALL treat each sample as read only once its reading is stored or refused under section 2.  
3. <a name="4.3"></a>Samples added while the phone is locked SHALL be stored after the phone is next unlocked, with none lost.  
4. <a name="4.4"></a>WHILE connected and no sample has ever been received, the source's state SHALL be `No readings received` ([platform 3.7](../platform/requirements.md#3.7)).  
5. <a name="4.5"></a>Glucose settings SHALL list every app or device that has written a glucose sample Medata has read, and SHALL let the user set each to `cgm` or `bgl`, `cgm` by default; a change SHALL apply to samples read after it and SHALL leave stored readings as they are.  
6. <a name="4.6"></a>WHEN the user disconnects and reconnects Apple Health, the system SHALL read the previous 90 days again as in 4.1.  

### 5. LibreLinkUp

**User Story:** As a user, I want Medata to fetch my readings from my LibreLinkUp account, so that they arrive when the sensor itself is out of reach.

**Acceptance Criteria:**

1. <a name="5.1"></a>The user SHALL connect LibreLinkUp by entering the account's email and password in Glucose settings; the system SHALL make one request to confirm them and SHALL show the source as working only when it succeeds.  
2. <a name="5.2"></a>IF the account follows no one or more than one person, THEN connecting SHALL fail and SHALL say which.  
3. <a name="5.3"></a>WHILE connected, the system SHALL fetch readings every 5 minutes while the app is in the foreground, at every app open, and in the background as often as the system allows, WHILE it is the selected `cgm` connection (5.8). Each fetch SHALL store every reading the account returns, its recent history included, under sections 2 and 7.  
4. <a name="5.4"></a>The system SHALL send at most one readings request in any 5 minutes, except the one request of 5.1.  
5. <a name="5.5"></a>WHEN LibreLinkUp signals that requests are too frequent or forces a new sign-in twice within an hour, the limit in 5.4 SHALL become one request in any 15 minutes until the user disconnects and reconnects.  
6. <a name="5.6"></a>IF a fetch fails, THEN the system SHALL keep every stored reading, SHALL show the reason and the time of the last successful fetch in Glucose settings, and SHALL try again at the next fetch under 5.3.  
7. <a name="5.7"></a>IF LibreLinkUp rejects the stored credentials, THEN the system SHALL stop fetching and SHALL show the source as not working until the user enters them again.  
8. <a name="5.8"></a>Glucose settings SHALL offer the `cgm` connection as a choice between `Sensor` and `LibreLinkUp`, changed only by the user. The one not selected SHALL make no request and read nothing, SHALL keep its credentials or pairing, and SHALL show the state `Not selected`. The system SHALL NOT switch the selection itself, whatever state either is in.  

### 6. Libre 3+ sensor

**User Story:** As a user, I want Medata to read my glucose from the sensor I am wearing, so that readings arrive without the network or another app's account.

**Acceptance Criteria:**

1. <a name="6.1"></a>WHEN the user chooses to pair in Glucose settings, the system SHALL request Bluetooth access ([platform 3.4](../platform/requirements.md#3.4)), search for Libre 3+ sensors in range, show each one found by the name it announces, and pair with the one the user confirms. Pairing SHALL be possible only with the app in the foreground.  
2. <a name="6.2"></a>WHILE a sensor is paired and in range, the system SHALL read its glucose values from the sensor itself and store them under sections 1 and 2, with the app in the foreground or background, the phone locked or unlocked, and with no network request.  
3. <a name="6.3"></a>A reading the sensor produces while connected SHALL be stored, or refused under section 2, within 10 seconds of its time.  
4. <a name="6.4"></a>WHEN the sensor comes back into range, or the system has ended the app in the background, the system SHALL resume reading with no action from the user.  
5. <a name="6.5"></a>WHEN reading resumes after a break, the system SHALL store the readings for the break that the sensor still holds.  
6. <a name="6.6"></a>Glucose settings SHALL show exactly one of the sensor states in the table below, with the time of the last reading read from the sensor.  
7. <a name="6.7"></a>IF a paired sensor's values cannot be read, THEN the system SHALL store nothing from it, SHALL show `Cannot read sensor` with the reason, and SHALL leave other sources and stored readings as they are.  
8. <a name="6.8"></a>WHEN the paired sensor has ended, the system SHALL show `Sensor ended` and SHALL read a new sensor only after the user pairs it as in 6.1; readings from the ended sensor SHALL be kept.  
9. <a name="6.9"></a>Pairing a sensor while another is paired SHALL replace that pairing.  
10. <a name="6.10"></a>Reading the sensor SHALL NOT need the vendor's app or account; the vendor's app MAY stop receiving from a sensor once it is paired with Medata.  

| State | Shown while |
| --- | --- |
| `Not paired` | no sensor is paired |
| `Not selected` | a sensor is paired and LibreLinkUp is the selected `cgm` connection (5.8) |
| `Bluetooth off` | a sensor is paired and Bluetooth is switched off |
| Bluetooth access denied | as [platform 3.6](../platform/requirements.md#3.6) |
| `Searching` | a pairing search is running, or a paired sensor has not yet been found since launch |
| `Connected` | a reading was read from the sensor in the last 3 minutes |
| `No signal` | a sensor is paired and no reading has been read from it for more than 3 minutes |
| `Cannot read sensor` | the sensor is in range and its values cannot be read (6.7) |
| `Sensor ended` | the paired sensor has reached the end of its life (6.8) |

### 7. Deleted readings

**User Story:** As a user, I want a reading I deleted to stay deleted, so that delete means gone for glucose too.

**Acceptance Criteria:**

1. <a name="7.1"></a>LibreLinkUp and the sensor SHALL store no `cgm` reading timed at or before the latest `cgm` reading the user has deleted. Every later one SHALL be stored under section 2 whenever it arrives: a reading taken while the phone was out of the sensor's reach comes after later ones.  
2. <a name="7.2"></a>The first delivery after the user connects LibreLinkUp, pairs a sensor or changes the `cgm` connection (5.8) SHALL be exempt from 7.1.  
3. <a name="7.3"></a>Apple Health SHALL deliver a deleted reading again only by the re-read of 4.6.  
4. <a name="7.4"></a>WHEN a reading is deleted, the system SHALL keep nothing of it but the time 7.1 needs, one for all deletions: its disputed mark (2.3) goes with it, and no list of deleted readings or marks SHALL be held.  
5. <a name="7.5"></a>WHEN a reading is deleted, current glucose, trend, Home and the widgets SHALL show what they would show had it never been stored, without waiting for a new reading.  

### 8. Current glucose and trend

**User Story:** As a user, I want one current glucose value everywhere, with a meter reading taking precedence just after I take it, so that every screen and the dose agree.

**Acceptance Criteria:**

1. <a name="8.1"></a>The current glucose at an instant, now or past, SHALL be the latest `bgl` reading taken within the hold window before that instant; with none, the latest reading of either provenance taken at or before that instant; with none, absent. A reading timed later than the instant SHALL NOT count.  
2. <a name="8.2"></a>The hold window SHALL be 15 minutes by default and settable in Glucose settings from 5 to 30 minutes in steps of 5.  
3. <a name="8.3"></a>Every surface and every calculation that uses current glucose SHALL take it from 8.1 applied to the stored readings, with its time and provenance, and SHALL agree at the same instant.  
4. <a name="8.4"></a>A reading's age SHALL be counted from the time it was taken.  
5. <a name="8.5"></a>The trend at an instant SHALL be the least-squares slope, in mmol/L per minute, of the `cgm` readings of the 30 minutes before it when there are at least two spanning at least 10 minutes; otherwise of the `bgl` readings of those 30 minutes on the same condition; otherwise absent. The two provenances SHALL NOT be mixed.  
6. <a name="8.6"></a>The trend SHALL be shown as one of seven states by the table below, as an arrow, and as nothing when absent.  

| Slope magnitude, mmol/L per minute | State |
| --- | --- |
| below 0.056 | steady |
| 0.056 to below 0.111 | rising slowly or falling slowly |
| 0.111 to below 0.166 | rising or falling |
| 0.166 and above | rising fast or falling fast |

### 9. Target range

**User Story:** As a user, I want to set my target range and see by colour whether my glucose is low, in range or high, so that a glance tells me where I am against the range I am aiming for.

**Acceptance Criteria:**

1. <a name="9.1"></a>The target range SHALL be from its lower bound to its upper bound, inclusive, 3.9 to 10.0 mmol/L until the user sets them; it is the band the Graph shades ([records 11.7](../records/requirements.md#11.7)).  
2. <a name="9.2"></a>The user SHALL be able to set the lower bound from 3.0 to 6.0 mmol/L and the upper bound from 6.1 to 15.0 mmol/L, each to one decimal place, in Glucose settings; a change SHALL show on the Graph and in the status colour of every reading shown (9.4) without further action, and SHALL change no stored reading.  
3. <a name="9.3"></a>A reading's status SHALL be low when its value is below the lower bound, high when it is above the upper bound, and in range otherwise.  
4. <a name="9.4"></a>The current glucose value on Home and on every widget, and the value on every glucose row in Records ([records 9.9](../records/requirements.md#9.9)), SHALL be drawn in its status colour: red for low, green for in range, amber for high ([visual/MASTER.md](../platform/visual/MASTER.md)), however old the reading is.  
5. <a name="9.5"></a>WHERE the system draws a widget without full colour, as on the Lock Screen or in a tinted Home Screen, the value SHALL be shown in the colour the system gives, with nothing added in place of the status colour.  
6. <a name="9.6"></a>Status SHALL change nothing but that colour: no glyph, label, sound, notification or other copy SHALL follow from it.  

### 10. Home

**User Story:** As a user, I want to open the app to my glucose and the four things I record by hand, so that a glance or one tap is all Home costs.

**Acceptance Criteria:**

1. <a name="10.1"></a>Home's topmost and largest content SHALL be the current glucose in mmol/L to one decimal place, with its age, its provenance and, when a trend exists, the trend arrow, however old the reading is; the value is in its status colour (9.4).  
2. <a name="10.2"></a>The age SHALL advance each minute with no new reading, and WHEN a reading is stored, changed or deleted Home SHALL follow ([records 1.4](../records/requirements.md#1.4)).  
3. <a name="10.3"></a>WHILE no reading is stored, Home SHALL show `—` in place of the value, with no age, provenance, arrow or other copy.  
4. <a name="10.4"></a>WHEN the current glucose is tapped, the system SHALL select the Graph tab.  
5. <a name="10.5"></a>Below the glucose, Home SHALL show what [dosing](../dosing/) defines for Home.  
6. <a name="10.6"></a>Below that, Home SHALL show four buttons in a 2 × 2 grid — `Carbs`, `Insulin`, `Glucose` and `Activity` — each opening the entry sheet in that mode ([records 2.1](../records/requirements.md#2.1)).  
7. <a name="10.7"></a>Home SHALL show nothing else, except what developer mode adds: no chart, totals, source state or summary.  

### 11. Widgets

**User Story:** As a user, I want my glucose on the Lock Screen and Home Screen, so that I can see it without opening the app.

**Acceptance Criteria:**

1. <a name="11.1"></a>The system SHALL offer one glucose widget in the four layouts below. Every layout SHALL show the current glucose as Home does (10.1): the value in mmol/L to one decimal place, its age, its provenance and, when a trend exists, the trend arrow, however old the reading is, with the status colour where the layout has colour (9.4, 9.5).  
2. <a name="11.2"></a>A widget SHALL show only the current glucose and trend of section 8 from the stored readings; WHEN a reading is stored, changed or deleted, the app SHALL ask the system at once to refresh the widgets, and the widgets SHALL show the result at the next refresh the system allows.  
3. <a name="11.3"></a>WHILE no reading is stored, a widget SHALL show `—` as Home does (10.3).  
4. <a name="11.4"></a>With no new reading arriving and without the app running, a widget's age SHALL advance, its trend arrow SHALL go when the trend becomes absent, and it SHALL move from a `bgl` reading to a later `cgm` reading when the hold window ends.  
5. <a name="11.5"></a>A widget MAY read the stored LibreLinkUp credentials ([platform 3.2](../platform/requirements.md#3.2)) and fetch readings itself WHILE LibreLinkUp is the selected `cgm` connection (5.8); its requests SHALL count toward the limits of 5.4 and 5.5 together with the app's, and what it fetches SHALL be shown by the widgets at once and stored by the app under sections 2 and 7 when the app next runs, so that a widget and Home agree (8.3) and no fetched reading is lost. A widget SHALL make no other network request. WHILE it can get nothing newer, it SHALL show the state it last had, aged under 11.4.  
6. <a name="11.6"></a>Every layout SHALL carry one refresh control: a button showing the system refresh symbol (`arrow.clockwise`) alone, with no word, or the whole widget where the layout has no room for the button. WHEN it is tapped, the widget SHALL refresh in place from the stored readings, without opening the app, so that one tap always shows the latest stored reading whatever the system's refresh allowance. On a locked phone the tap SHALL act once the phone is unlocked. WHERE a layout cannot carry such an action, the tap SHALL open the Graph ([platform 6.7](../platform/requirements.md#6.7)).  
7. <a name="11.7"></a>A widget SHALL carry no source state, error, privacy or disclaimer copy.  

| Layout | Adds to 11.1 |
| --- | --- |
| Lock Screen, circular | nothing |
| Lock Screen, rectangular | nothing |
| Lock Screen, rectangular with chart | the `cgm` readings of the last 3 hours as a line |
| Home Screen, small (also StandBy) | three buttons, for carbohydrate entry, insulin entry and capture, each opening that destination in the app ([platform 6.7](../platform/requirements.md#6.7)) |

### 12. Glucose settings

**User Story:** As a user, I want one screen for everything about where my glucose comes from, so that connecting and checking a source is done in one place.

**Acceptance Criteria:**

1. <a name="12.1"></a>The Glucose screen in Settings ([platform 8.1](../platform/requirements.md#8.1)) SHALL hold, and only hold: the `cgm` connection choice (5.8); Apple Health, LibreLinkUp and the sensor, each with its state (3.2, 6.6), the time of its last reading and its connect or disconnect action; the Apple Health writers (4.5); the hold window (8.2); the target range (9.2); and the count of disputed readings (2.3).  
2. <a name="12.2"></a>LibreLinkUp's entry SHALL also show the time of its last successful fetch (5.6).  
3. <a name="12.3"></a>The states and times on the screen SHALL follow the sources with no action from the user while the screen is showing.  
4. <a name="12.4"></a>The screen SHALL carry only what is needed to connect and to act on a state: no medical, privacy or reassurance copy.  
