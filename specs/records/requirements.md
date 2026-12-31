# Records — Requirements

## Introduction

Records is the event log and the surfaces that read and write it by hand: the entry sheet for carbohydrate, insulin, glucose and activity, quick-add presets, the Records timeline, the Graph, deletion and the export archive. Every other capability stores what it records as events here, so the user has one history, one place to delete from and one archive to take away.

## Non-Goals

- Importing or restoring an export archive, and export formats other than the one archive.
- Undoing a deletion.
- Editing a `cgm` reading, an imported reading, or a meal from Records; a meal is changed in meal detail ([estimation](../estimation/)).
- Search in Records, and filters other than by record type.
- Totals, averages, summaries or statistics on any surface.
- Importing workouts or any other activity from Apple Health or a watch; activity is entered by hand.
- Activity intensity, effort, heart rate or energy figures.
- Writing anything to Apple Health.
- A food lookup for typed carbohydrate; a spoken food is looked up ([voice](../voice/)).
- Showing an event's time in the zone it was entered in; every time is shown in the device's current zone.
- What a meal record holds, meal detail and the meal row's markers ([estimation](../estimation/)).
- Glucose sources, deduplication and the meaning of `cgm` and `bgl` ([glucose](../glucose/)).
- The dose shown beside a carbohydrate figure, the insulin sheet's opening value, and insulin product names ([dosing](../dosing/)).

## Requirements

### 1. Event log

**User Story:** As a user, I want everything I record kept as one history in one form, so that any kind of record can be listed, charted, deleted and exported the same way.

**Acceptance Criteria:**

1. <a name="1.1"></a>Each recorded fact SHALL be one event with an identity, a time and one of the types meal, intake, insulin, glucose and activity.  
2. <a name="1.2"></a>A build that adds an event type SHOULD open the previous build's database without discarding or changing any event; WHERE that is not simple to do, the stored data is discarded as [platform 1.4](../platform/requirements.md#1.4) says.  
3. <a name="1.3"></a>The system SHALL store instants in UTC to the millisecond and SHALL show them in the device's current time zone.  
4. <a name="1.4"></a>WHEN an event is written, changed or deleted, by the user or in the background, every screen of the app showing events SHALL show the change with no action from the user.  
5. <a name="1.5"></a>A write, change or deletion of several events at once SHALL apply to all of them or to none.  
6. <a name="1.6"></a>A day SHALL run from local midnight to the next local midnight in the device's current time zone, a week from Monday to Sunday, and a month as the calendar month, wherever this spec names one.  
7. <a name="1.7"></a>Every event SHALL keep the device's time zone, by name and by its offset from UTC in minutes, as it stood when the event was written; a later change to the event SHALL NOT alter it. It SHALL be shown nowhere and SHALL be in the export archive.  

### 2. Entry sheet

**User Story:** As a user, I want one sheet that opens ready for what I am recording, so that an entry takes a few touches.

**Acceptance Criteria:**

1. <a name="2.1"></a>The entry sheet SHALL have four modes — carbohydrate, insulin, glucose and activity — SHALL open in the mode its entry point names, and SHALL offer a menu that switches to another mode.  
2. <a name="2.2"></a>Every mode's form SHALL offer the record's time, which the user MAY set earlier than now and SHALL NOT be able to set later; a new record whose time the user did not set SHALL be stored at the instant of saving.  
3. <a name="2.3"></a>A number field SHALL take digits from the right against its fixed decimal places (glucose and alcohol one; insulin, carbohydrate and minutes none), so `121` in glucose reads `12.1`; the delete key SHALL remove the rightmost digit, and removing the last SHALL leave the field empty. The insulin and glucose modes SHALL open with the number pad showing.  
4. <a name="2.4"></a>WHEN a field already holds a value as the sheet opens, the first digit typed SHALL replace that value and a first press of delete SHALL empty the field.  
5. <a name="2.5"></a>A keystroke that would take a number above its maximum SHALL be discarded.  
6. <a name="2.6"></a>The save control SHALL be disabled until every required value is present and within its range.  
7. <a name="2.7"></a>Counted from the sheet appearing, with each digit and each tap counting one, a record SHALL be savable within the interactions below.  

| Job | Interactions |
| --- | --- |
| Carbohydrate from a preset | 1 |
| Insulin at the opening value | 1 |
| Glucose, any valid value | 4 |
| Activity of the same kind as the last one | 1 |

### 3. Carbohydrate entry

**User Story:** As a user, I want to record carbohydrate I already know, so that food I did not photograph is still in my history.

**Acceptance Criteria:**

1. <a name="3.1"></a>The carbohydrate mode SHALL open on the list of quick-add presets (section 4), followed by `Enter amount`, which shows the amount form.  
2. <a name="3.2"></a>The amount form SHALL accept carbohydrate in whole grams from 1 to 999 and, optionally, protein and fat in whole grams from 0 to 999 and alcohol in standard drinks from 0.1 to 30.0 to one decimal place, one standard drink being 10 g of alcohol. WHERE protein, fat or alcohol is entered, carbohydrate MAY be 0 g. A macro left empty SHALL be stored as absent and an entered `0` as zero; alcohol left empty SHALL be stored as absent.  
3. <a name="3.3"></a>Saving SHALL write one intake event marked `manual`, with a save control labelled with the amount (`Save 62 g`), and with the alcohol where it is entered (`Save 17 g · 2.2 std`); the insulin sheet then opens where [dosing 8.6](../dosing/requirements.md#8.6) says.  
4. <a name="3.4"></a>The amount form SHALL offer a second action that saves the entry and also creates a preset from it, asking only for the preset's name, with a label that names both; [dosing 8.6](../dosing/requirements.md#8.6) applies to it as to 3.3.  

### 4. Quick-add presets

**User Story:** As a user, I want the things I eat often one tap away, so that recording them costs nothing.

**Acceptance Criteria:**

1. <a name="4.1"></a>A preset SHALL hold a name of 1 to 40 characters, which MAY be emoji alone, a carbohydrate amount in whole grams from 1 to 999, and optional protein, fat and alcohol as 3.2 gives them, with carbohydrate from 0 where protein, fat or alcohol is held; two presets MAY share a name.  
2. <a name="4.2"></a>The preset list SHALL be in alphabetical order of name.  
3. <a name="4.3"></a>WHEN a preset is tapped, the system SHALL write one intake event marked `quick add` with the preset's values at that instant, with no confirmation, and SHALL close the sheet once the write has succeeded; the insulin sheet then opens where [dosing 8.6](../dosing/requirements.md#8.6) says. The preset list offers no time, except WHERE the sheet was opened with a time already set ([dosing 15.3](../dosing/requirements.md#15.3)): it SHALL then show that time, let the user change it (2.2), and write the intake at it.  
4. <a name="4.4"></a>From the preset list the user SHALL be able to add, rename, change and delete presets.  
5. <a name="4.5"></a>Changing or deleting a preset SHALL NOT change any event written from it.  
6. <a name="4.6"></a>WHEN storage is first created, it SHALL hold the presets `A pint` 17 g with 2.2 standard drinks, `🥣 Weetbix` 37 g and `Chips` 40 g; a preset the user deletes SHALL NOT return.  
7. <a name="4.7"></a>A preset created from a meal SHALL take the carbohydrate total the meal displays at that moment, with no macros, and SHALL keep no reference to the meal: changing or deleting the meal leaves the preset as it is.  

### 5. Insulin entry

**User Story:** As a user, I want to record a dose as I take it, so that my insulin history is complete.

**Acceptance Criteria:**

1. <a name="5.1"></a>The insulin mode SHALL accept whole units from 1 to 60 and a kind, bolus or basal.  
2. <a name="5.2"></a>Saving SHALL write one insulin event holding the units, the kind and the product name set for that kind in the insulin settings ([dosing](../dosing/)); the sheet SHALL NOT ask for the product.  
3. <a name="5.3"></a>The save control SHALL name the units and the kind (`Save 12 U bolus`).  

### 6. Glucose entry

**User Story:** As a user, I want to record a reading from my meter, so that it sits beside my sensor's readings.

**Acceptance Criteria:**

1. <a name="6.1"></a>The glucose mode SHALL accept a value from 1.0 to 30.0 mmol/L to one decimal place.  
2. <a name="6.2"></a>Saving SHALL write one glucose event with provenance `bgl`, marked `manual`; how it is treated from then on is defined by [glucose](../glucose/).  

### 7. Activity entry

**User Story:** As a user, I want to record exercise in two taps, so that it is in my history when I look at what my glucose did.

**Acceptance Criteria:**

1. <a name="7.1"></a>The activity mode SHALL accept a kind — swim, water polo, cycle, run, walk, gym or other — and, optionally, a duration in whole minutes from 1 to 999.  
2. <a name="7.2"></a>The mode SHALL open with the kind of the stored `manual` activity that has the latest time selected, or walk when there is none.  
3. <a name="7.3"></a>Saving SHALL write one activity event marked `manual`; a duration left empty SHALL be stored as absent.  
4. <a name="7.4"></a>An activity's instant SHALL be the time it ended.  

### 8. Editing

**User Story:** As a user, I want to correct a record I typed wrongly, so that I do not have to delete it and start again.

**Acceptance Criteria:**

1. <a name="8.1"></a>The editable records SHALL be every intake, every insulin dose, every glucose reading marked `manual` and every activity marked `manual`. WHEN the user taps one in Records, the system SHALL open the entry sheet on that record's form, filled with its values and time, with no mode menu, preset list or preset action.  
2. <a name="8.2"></a>Saving an edit SHALL change that event's values, SHALL keep its identity and its mark (`manual` or `quick add`), and SHALL keep its time unless the user changed it.  
3. <a name="8.3"></a>An edit SHALL accept the same values, ranges and times as a new entry of that mode.  
4. <a name="8.4"></a>An edited insulin dose SHALL keep its product name unless its kind changes, and SHALL then take the product name set for the new kind.  
5. <a name="8.5"></a>Closing the sheet without saving SHALL leave the event unchanged.  

### 9. Records timeline

**User Story:** As a user, I want one list of everything I have recorded, so that I can check what was logged and when.

**Acceptance Criteria:**

1. <a name="9.1"></a>Records SHALL list every meal, intake, insulin dose, glucose reading and activity ever recorded whose type is switched on in the filter (9.2), newest first, with records at the same time always in the same order. Each row SHALL show a symbol for its type, the value line below, and its date and time.  
2. <a name="9.2"></a>A filter menu SHALL list `Meals`, `Carbs`, `Insulin`, `bgl`, `cgm` and `Activity`, each switched on or off; all are on when the app is first used, the choice SHALL be kept between launches, and the filter control SHALL look different while any type is off. WHILE any type is off, Records SHALL name the types switched off under its title (`Meals and bgl hidden`), in the filter's order.  
3. <a name="9.3"></a>Two or more `cgm` readings of one day with no other listed record between them SHALL show as one collapsed row giving their count and the times of the first and last.  
4. <a name="9.4"></a>WHEN a collapsed row is tapped, its readings SHALL be listed in place under it; tapping it again SHALL collapse them. A run SHALL be open WHILE any reading in it was in a run the user opened and has not since closed; every run is collapsed after a relaunch.  
5. <a name="9.5"></a>A record that arrives or changes while Records is showing SHALL take its place under 9.1 and 9.3. WHILE the list is scrolled away from its top, the topmost visible record SHALL keep its position on screen unless that record is removed.  
6. <a name="9.6"></a>Outside `Select`, a meal row SHALL open meal detail, an editable record's row SHALL open its editor (8.1), a collapsed row SHALL open as 9.4 describes, and every other row SHALL open nothing.  
7. <a name="9.7"></a>WHEN no record matches the filter, or none exists, Records SHALL show an empty state titled `No records` with no description or action.  
8. <a name="9.8"></a>With 1,000,000 glucose readings (about two years of `cgm` readings at one a minute) and 20,000 other events stored, Records SHALL show its first rows within 1 second of the tab being selected on the reference device.  
9. <a name="9.9"></a>A glucose row's value SHALL be drawn in the status colour [glucose 9.4](../glucose/requirements.md#9.4) defines; a collapsed row SHALL carry no status colour.  

| Type | Value line |
| --- | --- |
| Meal | Carbohydrate total and plate mass, `47 g carbs · ≈ 214 g`, with the markers [estimation](../estimation/) defines |
| Intake | `30 g` and `manual` or `quick add`; where alcohol is recorded, the standard drinks after the grams, `17 g · 2.2 std` |
| Insulin | `12 U` and `Bolus` or `Basal` |
| Glucose | `6.2 mmol/L` and `cgm` or `bgl` |
| Activity | The kind and, where recorded, the duration, `Walk 45 min` |

### 10. Deletion

**User Story:** As a user, I want to delete one record or many, and for delete to mean gone, so that my history holds only what I want kept.

**Acceptance Criteria:**

1. <a name="10.1"></a>Every row for a single record SHALL be deletable by a swipe that reveals a `Delete` control; tapping that control SHALL delete the record with no further confirmation, and the swipe alone SHALL delete nothing. A collapsed row SHALL offer no swipe.  
2. <a name="10.2"></a>`Select` SHALL let the user mark rows; marking a collapsed row marks every reading then in it. `Select All` SHALL mark every record of the types switched on in the filter, `Deselect All` SHALL clear the marks, and switching a type off in the filter SHALL clear the marks on its records.  
3. <a name="10.3"></a>`Delete (n)` SHALL show the number of marked records and SHALL delete them after a confirmation naming that number.  
4. <a name="10.4"></a>`Delete by Date…` SHALL take a from date and a to date no earlier than it, show the number of records of every type from the start of the first day to the end of the last as the dates change, and delete them after a confirmation naming the count.  
5. <a name="10.5"></a>`Delete All Records…` SHALL delete every event of every type after a confirmation naming the total count.  
6. <a name="10.6"></a>A confirmation SHALL carry only the action and the count, with the noun singular for one and plural otherwise; `Delete by Date…` and `Delete All Records…` SHALL act on every type whatever the filter.  
7. <a name="10.7"></a>A bulk deletion SHALL delete those records counted in its confirmation that still exist, and no other; a record that arrives after the count is not deleted.  
8. <a name="10.8"></a>Deleting an event, singly or in bulk, SHALL remove with it everything any spec holds that belongs to it or derives from it (product rule 15); each owning spec defines what that is.  
9. <a name="10.9"></a>IF something belonging to a deleted event could not be removed with it, THEN the system SHALL NOT show, export or send any of it, and SHALL retry its removal at each launch until it is gone.  
10. <a name="10.10"></a>Deletion SHALL NOT remove presets or settings.  
11. <a name="10.11"></a>IF a deletion fails, THEN no record SHALL be removed and Records SHALL say that the delete failed.  
12. <a name="10.12"></a>With 1,000,000 glucose readings and 20,000 other events stored, the count in `Delete by Date…` SHALL follow a date change within 300 ms, and after `Delete All Records…` is confirmed Records SHALL show its empty state within 3 seconds, on the reference device.  

### 11. Graph

**User Story:** As a user, I want to see my glucose, food, insulin and activity on one time axis, so that I can see what moved my levels.

**Acceptance Criteria:**

1. <a name="11.1"></a>The Graph SHALL chart 3, 6 or 12 hours (11.15), one day, one week or one month (1.6), plotting every reading and record in the period at its own time and value; nothing SHALL be totalled, averaged, smoothed, binned or thinned, in any range.  
2. <a name="11.2"></a>`cgm` readings SHALL plot as one line with a gap wherever consecutive readings are more than 15 minutes apart; a reading with a gap on both sides SHALL plot as a point. The latest `cgm` reading in the period SHALL be marked with its value and time; dragging the mark along the line SHALL show the reading nearest the finger, and the mark SHALL stay on that reading when let go, until it is dragged again or the user steps to another period.  
3. <a name="11.3"></a>`bgl` readings SHALL plot as markers, distinct from the line and joined to each other by their own dashed line when there are two or more; they SHALL NOT join the `cgm` line.  
4. <a name="11.4"></a>Each meal and intake SHALL plot as a bar of its displayed carbohydrate total against a grams axis whose maximum is at least the tallest bar in the period, labelled in the bars' colour in the same column as the glucose axis's labels; a meal with no carbohydrate total SHALL plot no bar.  
5. <a name="11.5"></a>Each insulin dose SHALL plot as a marker in a strip clear of the glucose line, with bolus and basal distinguishable; in the Day range and shorter each marker SHALL be labelled with its units. Each dose SHALL also shade the insulin of it still on board: an area in its kind's colour whose height is its units at its time and falls to nothing as it is used up, by the curve of [dosing 5.1](../dosing/requirements.md#5.1) for a bolus and evenly over 24 hours for a basal dose. The areas SHALL be drawn over one another and not added up, so the shading is deeper where doses overlap; a dose from before the period SHALL shade the part that reaches into it. The shading SHALL enter no calculation.  
6. <a name="11.6"></a>Each activity whose span overlaps the period SHALL plot as a shaded span ending at its time and as long as its duration, drawn behind the other series and cut at the period's edges; an activity with no duration SHALL plot as a marker at its time.  
7. <a name="11.7"></a>The chart SHALL shade the target range that [glucose](../glucose/) defines.  
8. <a name="11.8"></a>Buttons SHALL switch the carbohydrate, glucose and insulin series on and off. An options sheet SHALL offer the same switches, a switch for the target range, and the glucose axis as automatic or with a fixed maximum from 8 to 25 mmol/L. These choices SHALL be kept between launches.  
9. <a name="11.9"></a>WHILE the glucose axis has a fixed maximum, a reading above it SHALL plot at the top edge of the chart.  
10. <a name="11.10"></a>Controls SHALL step to the previous and the next period, a range of hours stepping by its own length, and return to the current one; the next and return controls SHALL be disabled while the current period shows.  
11. <a name="11.11"></a>WHILE the period holds no glucose reading, the chart SHALL show the other series and the label `no glucose data`.  
12. <a name="11.12"></a>The chart SHALL have the page. In the Day range a `Records` button, off at every launch, SHALL list that day's meals, intakes and doses below the chart; a meal row SHALL open meal detail and the other rows SHALL open nothing. With none the list SHALL show nothing.  
13. <a name="11.13"></a>The Graph SHALL offer no deletion and no entry.  
14. <a name="11.14"></a>WHEN the period or the recorded data changes, the chart SHALL show the new state within 300 ms on the reference device for a month holding 45,000 glucose readings.  
15. <a name="11.15"></a>The period's title SHALL be the one control of the range: a menu of `3 hours`, `6 hours`, `12 hours`, `Day`, `Week` and `Month`, the one showing ticked. A range of hours SHALL end at the present and move with it while it is the current period, whether or not readings arrive. A range SHALL open on the period that holds the marked reading where the user dragged it there, hours having it in their middle as far as the present allows, and SHALL keep it marked; otherwise on the current period where that shows, and else on the one that holds the end of the period showing.  

### 12. Export

**User Story:** As a user, I want to take everything I have recorded out of the app as one file, so that my data is usable without Medata.

**Acceptance Criteria:**

1. <a name="12.1"></a>WHEN the user chooses Export in Settings, the system SHALL build one archive holding a database of every stored record with what belongs to it, and every meal's artefact files, and SHALL hand it to the system share sheet. The database SHALL also hold, as they stood when the archive was built: the insulin settings and scheduled doses ([dosing 10.1](../dosing/requirements.md#10.1)), the target range and hold window ([glucose 12.1](../glucose/requirements.md#12.1)), the quick-add presets, and the `noeat` choices ([dosing 15.4](../dosing/requirements.md#15.4)). It SHALL hold no credential ([platform 3.1](../platform/requirements.md#3.1)).  
2. <a name="12.2"></a>The archive SHALL open with a standard zip tool and its database with standard SQLite tools, with no Medata software.  
3. <a name="12.3"></a>The archive SHALL state its format version and the build stamp that wrote it.  
4. <a name="12.4"></a>The archive SHALL NOT contain anything developer mode collected, or any trace of a deleted record.  
5. <a name="12.5"></a>The archive SHALL hold the records as they stood at one moment: an event written while it is built is either wholly in it or wholly absent, a meal is in it with all its artefact files or not at all, and a write SHALL NOT wait for the archive.  
6. <a name="12.6"></a>WHILE the archive is being built, Settings SHALL show that it is.  
7. <a name="12.7"></a>WHEN the share has completed or been cancelled, the system SHALL remove its own copy of the archive; a copy left by an interrupted export SHALL be removed at the next launch.  
8. <a name="12.8"></a>IF the archive cannot be built, THEN the system SHALL say that the export failed and SHALL leave no partial archive.  
