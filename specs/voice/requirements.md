# Voice — Requirements

## Introduction

Voice records doses, food, glucose readings and activity from what the user says, to Siri from anywhere on the phone or into the entry sheet in the app. Its purpose is that a record costs one sentence, so that days are recorded whole. The records feed the dose arithmetic: a wrong number or food gives a wrong suggested dose.

## Non-Goals

- A voice assistant of Medata's own; outside the app, Siri is the way in.
- Working out or speaking a suggested dose.
- Starting a photo estimate by describing the meal.
- Working with Siri where Apple does not offer its custom app actions; the user's own shortcuts and dictation in the app do not depend on them (10.5).
- Languages other than English.
- A Live Activity.
- Building Medata for Android or the web; 10.4 keeps what voice does ready for them.

## Requirements

### 1. Recording a dose through Siri

**User Story:** As a user, I want to tell Siri the dose I took, so that it is recorded without opening the app.

**Acceptance Criteria:**

1. <a name="1.1"></a>WHEN the user asks Siri to add a bolus or basal dose of a stated number of units (`add 4 units bolus`), the system SHALL write one insulin event with those units and that kind, under the rules of [records 5](../records/requirements.md#5.1), without opening the app. Medata SHALL add no confirmation of its own; one that Siri asks by its own rule is Siri's.  
2. <a name="1.2"></a>IF the units are missing or are not a whole number from 1 to 60, or the kind is missing and 1.5 gives none, THEN Siri SHALL ask for that value alone and SHALL record nothing until it has it.  
3. <a name="1.3"></a>WHEN the event is stored, Siri SHALL say and show what was recorded, with its units, kind and time (`4 units bolus, 14:05`). It SHALL NOT say so where the write failed; it SHALL then say that nothing was recorded.  
4. <a name="1.4"></a>The units and kind recorded SHALL be those the user said, in every dose request of the script in 7.1.  
5. <a name="1.5"></a>The Voice screen of Settings SHALL have a switch, `Bolus when no kind is said`, off until the user turns it on. WHILE it is on, a spoken dose with no kind SHALL be recorded as a bolus, through Siri, a shortcut (10.2) and dictation (section 6) alike; a kind that is said SHALL always be the one recorded.  

### 2. Recording food through Siri

**User Story:** As a user, I want to tell Siri what I am eating, so that its carbohydrate is looked up and recorded for me.

**Acceptance Criteria:**

1. <a name="2.1"></a>WHEN the user asks Siri to record a food (`record a muffin`), the system SHALL look up its carbohydrate as section 3 says, SHALL write one intake event, and Siri SHALL say and show the food, its amount, its carbohydrate and where the figure came from (`Muffin, 80 g: 38 g carbohydrate, food database`). WHERE the lookup gives several foods ([lookup 2.4](../lookup/requirements.md#2.4)), Siri SHALL first ask which.  
2. <a name="2.2"></a>WHERE the request states an amount (`two muffins`, `150 grams of rice`), the figure SHALL be for that amount; otherwise it SHALL be for one usual portion, shown as assumed.  
3. <a name="2.3"></a>WHERE the request states the carbohydrate itself (`add 40 grams of carbs`), the system SHALL record that figure and look nothing up.  
4. <a name="2.4"></a>IF no source gives a figure, THEN Siri SHALL say so and ask for the carbohydrate in grams, and nothing SHALL be recorded until it is given.  
5. <a name="2.5"></a>The intake SHALL hold the protein and fat the lookup gives ([lookup 2.6](../lookup/requirements.md#2.6)), in whole grams. A food with 0 g of carbohydrate SHALL be recorded with them ([records 3.2](../records/requirements.md#3.2)).  
6. <a name="2.6"></a>WHERE the request states a drink's volume (`a pint of Guinness`, `half a pint of lager`, `200 ml of milk`), the volume SHALL be passed to the lookup as said ([lookup 1.3](../lookup/requirements.md#1.3)), and what Siri says and shows SHALL give the volume with the grams.  
7. <a name="2.7"></a>WHERE the lookup's answer gives the food's alcohol ([lookup 2.8](../lookup/requirements.md#2.8)), the intake SHALL hold it in standard drinks ([records 3.2](../records/requirements.md#3.2)).  

### 3. Looking up a food

**User Story:** As a user, I want a spoken food to be looked up as any other food is, so that its figure is one I can rely on.

**Acceptance Criteria:**

1. <a name="3.1"></a>The carbohydrate of a spoken food SHALL come from the food lookup ([lookup](../lookup/)), given the food and any amount and place the user said.  
2. <a name="3.2"></a>The record SHALL keep the words the user said beside what the lookup gave.  

### 4. Recording a measurement and an activity through Siri

**User Story:** As a user, I want to say a meter reading or an activity, so that every kind of record can be spoken.

**Acceptance Criteria:**

1. <a name="4.1"></a>WHEN the user asks Siri to record a glucose reading in mmol/L, the system SHALL write one glucose event under [records 6](../records/requirements.md#6.1), and Siri SHALL say and show it.  
2. <a name="4.2"></a>WHEN the user asks Siri to record an activity, with or without its minutes, the system SHALL write one activity event under [records 7](../records/requirements.md#7.1), and Siri SHALL say and show it.  
3. <a name="4.3"></a>WHERE a request of sections 1, 2 or 4 states a time not later than now (`twenty minutes ago`), the event SHALL have that time; otherwise the instant it is stored.  
4. <a name="4.4"></a>WHERE one sentence to Siri holds several records, Siri SHALL say and show a line for each record that was stored, and none for one that was not.  

### 5. Changing what was just recorded

**User Story:** As a user, I want to put right what Siri heard or matched, so that a mistake costs one touch or sentence.

**Acceptance Criteria:**

1. <a name="5.1"></a>The card Siri shows SHALL offer `Undo`, which removes the event, and `Adjust`, which opens it in Medata to be changed.  
2. <a name="5.2"></a>WHEN the user asks Siri to undo the last record, the system SHALL remove the last event recorded by voice and Siri SHALL say which it was.  
3. <a name="5.3"></a>`Undo` of a dose SHALL remove the dose and nothing else: a scheduled dose it had logged ([dosing 11.9](../dosing/requirements.md#11.9)) stays logged, its reminder is not renewed and its card does not come back.  

### 6. Dictating a record in the app

**User Story:** As a user, I want to speak a record on the entry sheet, so that I can record hands-busy and check it at a glance.

**Acceptance Criteria:**

1. <a name="6.1"></a>The entry sheet SHALL have a microphone control, with or without developer mode. Speech SHALL be turned into text on the phone only, and its audio SHALL NOT be stored.  
2. <a name="6.2"></a>WHEN the user has spoken, the sheet SHALL show the record it understood, in the mode that record belongs to, with its values in the sheet's own fields, and SHALL record nothing until the user taps its save control.  
3. <a name="6.3"></a>The values SHALL be adjustable by the controls the sheet has, a food's amount by a dial whose change alters its carbohydrate in proportion.  
4. <a name="6.4"></a>One sentence MAY hold several records (`a muffin and 4 units bolus`); the sheet SHALL list them and one tap SHALL save them all.  
5. <a name="6.5"></a>WHERE part of what was said is not understood, the sheet SHALL show the words and leave that field empty.  
6. <a name="6.6"></a>The sheet SHALL take a typed sentence as it takes a spoken one, under 6.2 to 6.5.  

### 7. Learning from daily use

**User Story:** As the developer, I want each spoken request kept with what became of it, so that the ones that went wrong are found and put right.

**Acceptance Criteria:**

1. <a name="7.1"></a>A script of at least 30 requests, worded as the user says them, SHALL be run against Siri three times before a build with a change to this spec is put on the phone, and SHALL report each request that was misunderstood, not taken to Medata, or recorded wrongly.  
2. <a name="7.2"></a>WHILE developer mode is on, the system SHALL keep for each spoken request that reaches Medata the words or values received, the source and food matched, what was recorded, and whether it was undone or changed afterwards; deleting the record in Records SHALL remove this too; `medata pull` SHALL copy these to the Mac with the developer's notes.  
3. <a name="7.3"></a>A request that the user undid or changed SHALL be listed first in the Mac's report, so that it can be added to the script of 7.1.  

### 8. What stays as it is

**User Story:** As a user, I want voice added beside what I use now, so that nothing I rely on is lost.

**Acceptance Criteria:**

1. <a name="8.1"></a>Capture and Log dose SHALL still open by Siri ([platform 7.1](../platform/requirements.md#7.1)).  
2. <a name="8.2"></a>Putting a build with voice on the phone SHALL keep every record on it.

### 9. Quick adds from what was recorded

**User Story:** As a user, I want to keep anything I have recorded as a quick add, so that the next time it takes one tap or one short sentence.

**Acceptance Criteria:**

1. <a name="9.1"></a>Every meal and intake SHALL offer `Save as quick-add`, on the card Siri shows and at any later time from Records. The name SHALL be filled in where the record has one, and one tap SHALL save it.  
2. <a name="9.2"></a>WHEN the user asks Siri to save the last meal or intake as a quick add, the system SHALL create it, and Siri SHALL say its name and carbohydrate.  
3. <a name="9.3"></a>WHEN the user says a quick add's name, to Siri or on the entry sheet, the record SHALL hold that quick add's values, as a tap on it gives ([records 4.3](../records/requirements.md#4.3)). WHERE several share the name, the user SHALL be asked which.

### 10. Speaking without naming the app

**User Story:** As a user, I want to say only what I am recording, so that speaking a record is as short as it can be.

**Acceptance Criteria:**

1. <a name="10.1"></a>WHILE Medata is on screen, Siri SHALL take every request in this spec without the app's name.  
2. <a name="10.2"></a>From anywhere else, a dose, a food, a meter reading and an activity SHALL each be recordable by a shortcut the user names and runs by saying that name, which asks only for what is missing (`quick dose`, `How many units?`, `4`). Settings SHALL show how to make each.  
3. <a name="10.3"></a>The system SHALL offer an action for the Action button, Lock Screen and Control Centre that opens the entry sheet already listening (section 6).  
4. <a name="10.4"></a>What can be said, the values each request takes and what it records SHALL be described once, apart from any one assistant or platform, and Siri and dictation SHALL both follow that description.  
5. <a name="10.5"></a>The user's shortcuts (10.2) and dictation (section 6) SHALL each record every kind of record where Siri's custom app actions are not offered.  
