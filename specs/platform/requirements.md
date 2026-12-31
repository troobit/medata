# Platform — Requirements

## Introduction

The platform is what every other spec stands on: where the user's data is kept and where it may travel, how Medata is built and how its developer tools are switched on, the shell the user navigates, and the visual rules every screen shares. It exists so that the capability specs (records, glucose, dosing, estimation, training) can each state their own behaviour without restating these foundations.

## Non-Goals

- A Medata account, backend, cloud sync, analytics or telemetry.
- A badge on the app icon, for glucose or for any count.
- A light theme, iPad or Mac layouts, or languages other than Irish/British English.
- Accessibility accommodations beyond what the system's own controls provide: no requirements for VoiceOver, large text sizes, Reduce Motion, Reduce Transparency, contrast ratios or touch-region sizes.
- Keeping stored data across a change of storage format: no migrations, no recovery from a damaged or newer database. This is specified before the first public release, not now.
- Age-based clean-up of stored meal artefacts; they live until their meal is deleted.
- The contents of each Settings screen, of Home, of any sheet and of the widgets; each belongs to the spec that owns its capability.
- Record shapes, deletion and the export archive's contents ([records](../records/)).
- How work on the repository is carried out (approval gates, commits, device sign-off); that is `AGENTS.md`.

## Requirements

### 1. Storage

**User Story:** As a user, I want my records kept on my phone in a plain, readable form, so that I and my other tools can use them.

**Acceptance Criteria:**

1. <a name="1.1"></a>The system SHALL keep all records in one SQLite database that standard SQLite tools open and read without Medata.  
2. <a name="1.2"></a>The system SHALL keep each meal's images, depth and mask as files outside the database.  
3. <a name="1.3"></a>The system SHALL NOT change a meal's artefact files once written.  
4. <a name="1.4"></a>WHEN a build's storage format differs from that of the stored database, the system SHALL discard the stored data and start empty.  
5. <a name="1.5"></a>WHILE the device is locked after its first unlock, the system SHALL store records that arrive in the background.  

### 2. Privacy

**User Story:** As a user, I want to know that my health data stays on my phone unless I send it somewhere, so that I can record without reservation.

**Acceptance Criteria:**

1. <a name="2.1"></a>The system SHALL write records, artefacts and settings only to the app's private storage and the storage it shares with its own widgets, except by a path in 2.2.  
2. <a name="2.2"></a>Data SHALL enter or leave the device only by the paths in the table below, each only under its condition. This table is the complete list; the behaviour of each path belongs to its owner.  
3. <a name="2.3"></a>The system SHALL make a network request only for a path in the table whose condition holds.  
4. <a name="2.4"></a>Nothing Medata sends by any path SHALL contain a device identifier, location, or the user's identity beyond the credentials that path needs, except the place a food is looked up at, as [lookup 4.2](../lookup/requirements.md#4.2) allows.  
5. <a name="2.5"></a>Diagnostic logs SHALL NOT contain glucose, insulin or carbohydrate values, images or credentials. A diagnostic log is what the app writes to the system log; what developer mode collects ([training 9.1](../training/requirements.md#9.1)) is stored data, not a diagnostic log.  
6. <a name="2.6"></a>The system SHALL mark capture bundles for exclusion from device backups.  

| Path | Direction | Data | Condition | Owner |
| --- | --- | --- | --- | --- |
| Apple Health | in | glucose samples | user grants access | [glucose](../glucose/) |
| LibreLinkUp | out / in | account credentials; readings | user connects | [glucose](../glucose/) |
| Libre sensor (Bluetooth) | in | readings | user pairs the sensor | [glucose](../glucose/) |
| Remote estimation | out / in | the user's provider key; the meal photo with its outlines and volumes; the model's estimate | Settings switch, off by default | [estimation](../estimation/) |
| Export archive | out | the user's records and artefacts | user shares it | [records](../records/) |
| Device backup | out / in | records, artefacts and settings; credentials in a form only this device can read | the user's own device backup, to iCloud or a computer | platform |
| Developer model host | out / in | a capture's photos, depth and lens parameters; the model's output | developer mode on and `Model host` on, local network only | [estimation](../estimation/) |
| Wired developer pull | out | bundles, notes, field screenshots, database | developer mode on, cable only | [training](../training/) |
| Phone runner | in / out | a model file and one capture from the Mac's corpus; the model's output and the run's figures | the developer runs the phone-run command; held by the runner, never by Medata | [training](../training/) |
| Speech language asset | in | on-device speech model | first use of dictation, on the entry sheet or in a note | [voice](../voice/), [training](../training/) |
| Siri | out / in | what the user says to Siri, handled by Apple, and what Medata answers | the user speaks to Siri | [voice](../voice/) |
| Online food lookup | out / in | the food, its amount and the place; the published figures found | `Online lookup` in Settings, off by default | [lookup](../lookup/) |
| Place search | out / in | the phone's position, to Apple's map search; the names of places there | `Use my location` in Settings, off by default | [lookup](../lookup/) |

### 3. Credentials and permissions

**User Story:** As a user, I want Medata to ask for access only when a feature needs it and to keep my passwords and keys safe, so that I stay in control.

**Acceptance Criteria:**

1. <a name="3.1"></a>The system SHALL keep vendor and model-provider credentials only in the device's secure credential storage; they SHALL NOT appear in records, logs, exports, notes or bundles, and no build SHALL contain one.  
2. <a name="3.2"></a>Stored credentials SHALL be usable by background refresh and by the widgets after the first unlock following a restart.  
3. <a name="3.3"></a>Stored credentials SHALL NOT be restored onto a different device from a backup.  
4. <a name="3.4"></a>The system SHALL request each permission only when the user first uses the feature that needs it; the request SHALL carry one line saying what the access is used for.  
5. <a name="3.5"></a>WHEN a permission is denied, the system SHALL disable only the feature that needs it.  
6. <a name="3.6"></a>WHILE a permission is denied, the system SHALL show that state where the feature would be, with a route to system settings, and SHALL NOT ask again.  
7. <a name="3.7"></a>WHERE the system does not reveal whether access was denied, WHILE no data has been received the feature SHALL state that none has been received and SHALL NOT claim that access was granted or denied.  

### 4. Builds and developer mode

**User Story:** As the developer, I want the build I use every day to be the build that ships, with my data-collection tools behind one switch, so that what I test is what users get.

This section is about Medata. The phone runner ([training 18](../training/requirements.md#18.2)) is an app of its own, which no user gets.

**Acceptance Criteria:**

1. <a name="4.1"></a>Medata SHALL have exactly two build configurations, Debug and Release; Release SHALL be the only one distributed.  
2. <a name="4.2"></a>A Debug build MAY replace the bundled models with stubs that give the same estimate for every capture; a Release build SHALL contain the bundled models and no stub.  
3. <a name="4.3"></a>IF a Release build is made without a bundled model, THEN the build SHALL fail naming the missing model.  
4. <a name="4.4"></a>The Developer screen in Settings SHALL offer one Developer mode switch, off by default, in every build.  
5. <a name="4.5"></a>WHILE developer mode is on, the system SHALL offer the note affordance, capture-bundle recording, field screenshots, weighed-mass entry, the estimation log, the benchmark and the developer settings that [training](../training/) and [estimation](../estimation/) define.  
6. <a name="4.6"></a>WHILE developer mode is off, the system SHALL show none of the items in 4.5 and SHALL record nothing those items record.  
7. <a name="4.7"></a>WHEN developer mode is turned off, the system SHALL keep what was collected while it was on.  
8. <a name="4.8"></a>The Developer screen SHALL show the size of what developer mode has collected and SHALL offer to delete it, with developer mode on or off.  
9. <a name="4.9"></a>Developer mode SHALL NOT of itself change an estimate: the same capture inputs SHALL give the same on-device estimate with it on or off, the developer settings of [estimation 13.11](../estimation/requirements.md#13.11), [13.13](../estimation/requirements.md#13.13) and [15.2](../estimation/requirements.md#15.2) apart.  

### 5. Build provenance and diagnostics

**User Story:** As the developer, I want every build to say exactly which code it is, so that a result seen on the phone can be tied to that code.

**Acceptance Criteria:**

1. <a name="5.1"></a>Every build SHALL carry a stamp `<git short sha>[-dirty]-<YYYYMMDD-HHMMSS>`, where `-dirty` appears only when tracked files differ from the commit.  
2. <a name="5.2"></a>The system SHALL log the stamp, the configuration, whether the models are bundled or stubs, and whether developer mode is on at every launch.  
3. <a name="5.3"></a>Events that occur more than once a second SHALL log at debug level only.  

### 6. Navigation

**User Story:** As a user, I want every part of the app one step away and every entry to return me where I was, so that recording never costs navigation.

**Acceptance Criteria:**

1. <a name="6.1"></a>The app SHALL show a tab bar with Home, Graph, Records and Settings, and Capture as its prominent tab.  
2. <a name="6.2"></a>The app SHALL launch to Home, unless it was opened by a link or a launcher.  
3. <a name="6.3"></a>WHEN Capture is selected, the system SHALL present the camera full-screen with the tab bar hidden; closing it SHALL return to the tab that was showing.  
4. <a name="6.4"></a>Carbohydrate, insulin, glucose and activity entry SHALL present as sheets over the current tab, and closing a sheet SHALL leave that tab as it was.  
5. <a name="6.5"></a>At most one of the capture surface and the entry sheets SHALL be presented at a time.  
6. <a name="6.6"></a>WHEN the capture surface or an entry sheet opens with no tab showing, as from a cold start, the system SHALL present it over Home.  
7. <a name="6.7"></a>The app SHALL accept links for capture, carbohydrate entry, insulin entry, glucose entry, activity entry, the entry sheet already listening ([voice 10.3](../voice/requirements.md#10.3)), the Graph and Records from any state, including when it is not running, and SHALL show the destination with no intermediate screen, except a first-use permission request (3.4) or as 6.10 defers it.  
8. <a name="6.8"></a>A link to carbohydrate, insulin, glucose or activity entry SHALL open the entry sheet directly in that mode.  
9. <a name="6.9"></a>A link SHALL NOT write a record or change a setting.  
10. <a name="6.10"></a>WHEN a link to a different destination arrives while a presented surface holds unsaved input or an estimate in progress, the system SHALL keep that surface and SHALL open the most recent such link's destination when it closes.  
11. <a name="6.11"></a>WHEN a link to a different destination arrives while a presented surface holds nothing unsaved and no estimate in progress, the system SHALL dismiss that surface and show the destination.  
12. <a name="6.12"></a>A link to the surface already presented, in the mode already showing, SHALL change nothing; another mode of the entry sheet is a different destination.  
13. <a name="6.13"></a>Every surface SHALL follow the interface orientation the system allows; a surface whose page in [visual/pages/](visual/pages/) names landscape SHALL be laid out for it, with every control it has in portrait.  
14. <a name="6.14"></a>Every surface that saves a record SHALL do so with one action whose label names what it writes.  
15. <a name="6.15"></a>Every surface that saves a record SHALL show success only after the write has succeeded.  
16. <a name="6.16"></a>IF a write fails, THEN the surface SHALL stay open with the entered values and SHALL say that the save failed.  

### 7. Launchers

**User Story:** As a user, I want to start a capture or a dose entry from outside the app, so that recording starts in one action.

**Acceptance Criteria:**

1. <a name="7.1"></a>The system SHALL offer three launchers — Capture, Log dose and Speak ([voice 10.3](../voice/requirements.md#10.3)) — as Control Centre and Lock Screen controls, as app-icon quick actions, and to Siri, Spotlight and Shortcuts.  
2. <a name="7.2"></a>WHEN a launcher is used, the system SHALL open its destination as a link does (6.7–6.12), asking nothing of the user beyond unlocking the device and what 6.7 excepts.  

### 8. Settings and About

**User Story:** As a user, I want Settings to be a short list of plainly named places, so that I can find a setting without reading.

**Acceptance Criteria:**

1. <a name="8.1"></a>Settings' top level SHALL hold only rows that open a screen or perform one action: Glucose, Capture, Insulin, Remote estimation, Food lookup, Voice, Export, About and Developer, and, WHILE developer mode is on, Estimation log and Benchmark.  
2. <a name="8.2"></a>About SHALL show an attribution for every bundled data source whose licence requires one, a one-paragraph summary of the estimation method, the line `Not a medical device`, and the build stamp.  
3. <a name="8.3"></a>About SHALL state that all processing is on the device where possible; WHILE remote estimation is on, it SHALL instead state that meal photos are sent to the named provider and model when estimating.  
4. <a name="8.4"></a>About's attributions SHALL be those in the licence records the build's model and food database carry ([training 2.6](../training/requirements.md#2.6)), each shown as recorded; WHERE a record says `licence not recorded` ([training 2.7](../training/requirements.md#2.7)), About SHALL show that line for it.  

### 9. Design system

**User Story:** As a user, I want every screen to look and behave like one current iOS app, so that nothing has to be learnt twice.

**Acceptance Criteria:**

1. <a name="9.1"></a>Every colour, type size, spacing and motion value on a surface Medata draws SHALL be a token defined in [visual/MASTER.md](visual/MASTER.md).  
2. <a name="9.2"></a>A build check SHALL fail on a colour written directly in a view.  
3. <a name="9.3"></a>Every UI element SHALL start from the system control that its entry in [visual/components.md](visual/components.md) names. A custom element MAY take its place where it serves the user better, or where there is no system equivalent, and SHALL be listed there with its reason.  
4. <a name="9.4"></a>Every surface Medata draws SHALL render dark regardless of the device's appearance setting.  
5. <a name="9.5"></a>On surfaces Medata draws, the accent colour SHALL appear only on the control that saves a record and in the brand mark; no other control SHALL use it.  
6. <a name="9.6"></a>WHILE an estimate is being computed, the system SHALL show the brand loading mark; every other wait SHALL show the system progress indicator.  
7. <a name="9.7"></a>An element that appears on more than one surface SHALL be listed as shared in [visual/components.md](visual/components.md) and SHALL look and behave identically on each.  
8. <a name="9.8"></a>The whole visible area of a control SHALL respond to touch.  

### 10. Source layout

**User Story:** As a developer, I want the project in Xcode to mirror the app's pages, so that I can see what exists and open the source for any page without searching.

A page is a tab's root screen, a screen pushed from it, the capture surface, or a sheet. The platform design holds the inventory of pages and their names.

**Acceptance Criteria:**

1. <a name="10.1"></a>Each page SHALL have one file or one folder in the app's source, named as the page inventory names it.  
2. <a name="10.2"></a>Interface code that only one page uses SHALL live in that page's file or folder.  
3. <a name="10.3"></a>Interface code that more than one page uses SHALL exist once, in a shared location, and SHALL NOT be copied into a page's folder.  
4. <a name="10.4"></a>The page files and folders SHALL sit together under one folder that holds nothing else.  
5. <a name="10.5"></a>WHERE following 10.1 to 10.4 would force duplicated code or a structure the platform's own conventions advise against, the source MAY depart from them, and each departure SHALL be listed in the design with its reason.  
