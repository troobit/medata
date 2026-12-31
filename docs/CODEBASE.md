# A way into the code

Medata is an iPhone app for people with type 1 diabetes, whose bodies make almost no insulin, so they inject it. How much depends on the carbohydrate in a meal, the glucose in their blood and the insulin still working from earlier. The app does three things:

- **Records** meals, insulin, glucose and activity in one database on the phone.
- **Estimates** a meal's carbohydrate from photos, on the phone, with no network.
- **Works out** a suggested dose from those records, and shows the arithmetic.

There is no server and no account. This page says what the parts are, follows two journeys through them, and lists where to start for a given change. What the app must do, and why, is in the [specs](../specs/README.md); unfamiliar words are in their [glossary](../specs/README.md#glossary). If you have not written Swift before, read [SWIFT_PRIMER.md](SWIFT_PRIMER.md) beside this page: it teaches the language from this code and makes one change by hand, start to finish.

## The shape of it

The rule to know first: **screens are in the app, everything else is in a Swift package.** The package builds for the Mac as well as the phone. Its tests therefore run in seconds without a simulator, and the Mac tools run the same estimator as the phone.

| Folder | What is in it |
| --- | --- |
| [`Medata/App/`](../Medata/App) | Start-up and wiring. `MedataApp.swift` is the entry point; `AppData.swift` makes every long-lived object, so read it to see what exists and what it is given |
| [`Medata/Pages/`](../Medata/Pages) | One folder for each page, named as the user sees it |
| [`Medata/Shared/`](../Medata/Shared) | Views and formatters used by more than one page |
| [`Medata/Resources/`](../Medata/Resources) | The food database, the list of remote models and, put there by `make models`, the models |
| [`MedataWidgets/`](../MedataWidgets) | The glucose widgets and the Control Centre buttons; a separate process from the app |
| [`Packages/MedataKit/`](../Packages/MedataKit) | The package: the library modules below, each with its tests |
| [`MedataTests/`](../MedataTests), [`MedataUITests/`](../MedataUITests) | The app's own tests, which need a simulator |
| [`Tools/`](../Tools) | Mac side. Python prepares data, trains and exports models; `Tools/medata` is a Swift command-line tool that copies captures from the phone, replays them and scores the results |
| [`Config/`](../Config) | Build settings, Info.plists, build scripts, and `bundled.json`, the record of what is in `Resources/` |
| [`specs/`](../specs), [`docs/`](.) | What the app must do; how to work on it |

### The package's modules

| Module | Its job |
| --- | --- |
| `Platform` | Opens the database; files, Keychain, developer mode, logging |
| `Records` | The event log every record goes through; hand entry, the timeline and Graph data |
| `Glucose` | Reads glucose from its sources, removes duplicates, decides the current value |
| `LibreLinkUp` | Client for LibreLinkUp, Abbott's service for sharing a sensor's readings, and the limit on how often it is asked |
| `Dosing` | The dose calculation, scheduled doses, reminders |
| `Estimation` | Photo to carbohydrate; the stored meal and its corrections |
| `FoodLookup` | A described food to its carbohydrate, from the quick adds, the food database and the online sources it is given ([FOOD_LOOKUP.md](FOOD_LOOKUP.md)) |
| `RemoteEstimation` | Sends a photo to a remote model, when the user has switched that on; the food lookup's online sources and its search for the place |
| `Voice` | What can be said, reading a dictated sentence, and filling in a spoken request; a food's figures come through the `FoodLookup` module's interface |
| `Training` | What developer mode collects, and the accuracy benchmark |
| `MedataKit` | Work that spans modules: the full list of tables, recording a meal, deletion, export |
| `Navigation` | Which tab, page or sheet is open, as plain state |
| `Launchers` | The three actions that open a page, offered to Siri, Shortcuts and Control Centre |
| `WidgetShared` | The glucose types, rules and file the app and widgets share |
| `Tokens` | Colours, type, spacing |
| `PhoneRun` | One model run on one capture, for the phone runner and the Mac's tool; no part of Medata |

An arrow means "depends on". Arrows implied by others are left out, so `Dosing` also reaches `Platform`.

```mermaid
flowchart TD
    MedataKit --> Glucose & Dosing & RemoteEstimation & Training & Voice
    Glucose --> Records & LibreLinkUp
    Dosing --> Records
    RemoteEstimation --> FoodLookup
    FoodLookup --> Estimation
    Voice --> Records
    Voice --> FoodLookup
    RemoteEstimation --> Estimation
    Training --> Estimation
    PhoneRun --> Training
    Estimation --> Records
    Records --> Platform
    LibreLinkUp --> Platform & WidgetShared
    Launchers --> Navigation
    Tokens
```

- `MedataKit`, the module, also depends on `Launchers` and `Tokens`, so the app links that one product and gets them all. The widgets link only `Launchers`, `LibreLinkUp`, `Platform`, `Tokens` and `WidgetShared`.
- `Dosing` needs the current glucose but cannot import `Glucose`. `MedataKit` hands it over as a value ([`DoseSources.swift`](../Packages/MedataKit/Sources/MedataKit/DoseSources.swift)). Do the same when one module needs another's data.
- The compiler enforces the arrows, through [`Package.swift`](../Packages/MedataKit/Package.swift). [SwiftLint](../.swiftlint.yml) enforces what it cannot: network requests only in `LibreLinkUp` and `RemoteEstimation`, colours only in `Tokens`, location only in `RemoteEstimation/PlaceSearch/`, no device identifier anywhere. The [platform design](../specs/platform/design.md#package-modules) owns the table; a new dependency changes it there first.

## Two journeys

### A photo becomes a recorded meal

1. **Open.** The Capture tab calls `AppRouter.open(.capture)`, and [`RootTabs`](../Medata/App/RootTabs.swift) presents [`CapturePage`](../Medata/Pages/Capture/CapturePage.swift).
2. **Aim.** [`CaptureSession`](../Medata/Pages/Capture/CaptureSession.swift) runs the camera. [`LiveReader`](../Medata/Pages/Capture/LiveReader.swift) reads its frames for tilt, distance and whether food is in view, and [`ShutterGate`](../Packages/MedataKit/Sources/Estimation/Capture/ShutterGate.swift) allows a photo or not.
3. **Shoot.** [`CaptureModel`](../Medata/Pages/Capture/CaptureModel.swift) passes the tap to [`CaptureFlow`](../Packages/MedataKit/Sources/Estimation/Capture/CaptureFlow.swift). The flow is a state machine: it takes an event and returns effects ("take a photo", "start the estimate") for the model to carry out. That keeps every decision testable without a camera.
4. **Estimate.** [`Estimator.run`](../Packages/MedataKit/Sources/Estimation/Pipeline/Estimator.swift) works in two halves. The first runs the models: the *segmenter* labels each pixel with a food, and the volume step prepares the shape. The second is plain arithmetic: volume, then grams by density, then carbohydrate from the food database, then a confidence. The same model outputs always give the same answer, which is what lets the Mac replay a capture.
5. **Ask a remote model,** only if switched on: [`RemoteRunner`](../Packages/MedataKit/Sources/Estimation/Remote/RemoteRunner.swift) sends the request through [`ProviderClient`](../Packages/MedataKit/Sources/RemoteEstimation/ProviderClient.swift).
6. **Review.** The result is a `MealDraft`, held in memory only. [`MealReviewPage`](../Medata/Pages/Capture/MealReview/MealReviewPage.swift) shows it through [`MealContent`](../Medata/Shared/Components/MealContent.swift), which meal detail uses too. Changes made there are kept beside the estimate, not over it.
7. **Record.** [`MealRecorder.recordMeal`](../Packages/MedataKit/Sources/MedataKit/MealRecorder.swift) writes the photo and other files, then the event, estimate and corrections in one transaction through [`MealStore`](../Packages/MedataKit/Sources/Estimation/Meal/MealStore.swift) and [`EventLog`](../Packages/MedataKit/Sources/Records/EventLog.swift).
8. **After.** Records and Graph follow `EventLog.changes()` and redraw. If the meal is recent and suggests a dose, [`EntryServices.offerBolus`](../Medata/Pages/Entry/EntryServices.swift) opens the insulin sheet.

The volume step has several methods for getting a food's shape, and uses the first in its [order](../Packages/MedataKit/Sources/Estimation/Volume/EstimateOrder.swift) that the capture allows. Three models are in a build, as `Config/bundled.json` lists: the segmenter and two *shape models*. The *depth-completion* model refines the depth sensor's reading; the *reconstruction* model works a shape out from the photo alone. Both shape models run in the app on the phone ([what has been checked](CHECKING_ESTIMATES.md#what-is-known-so-far)).

| What the phone gives | Methods that can supply the figure |
| --- | --- |
| Depth from its sensor | `depth`, `fused` (with depth completion), `scaled` (with reconstruction) |
| Two photos | `card` (a bank card in the picture) and `stereo` (points matched between the photos), both with reconstruction |
| One photo, no depth | None, so the capture is refused. `own`, the reconstruction at its own scale, is worked out and recorded, but the bundled model's scale is too far out for it to be chosen |

[MODEL_TRAINING.md](MODEL_TRAINING.md#the-shape-models) covers how the shape models are made.

### A glucose reading reaches Home and the widget

This follows LibreLinkUp. Apple Health joins at step 2.

1. **Fetch.** [`LibreLinkUpSource`](../Packages/MedataKit/Sources/Glucose/LibreLinkUpSource.swift) asks for readings when the app opens, on a timer while it runs, and from a background task ([`GlucoseRefresh`](../Medata/App/GlucoseRefresh.swift)). [`RequestGate`](../Packages/MedataKit/Sources/LibreLinkUp/RequestGate.swift) allows at most one request in five minutes, counted across the app and the widgets.
2. **Store.** Every source hands its readings to [`GlucoseIngestor`](../Packages/MedataKit/Sources/Glucose/GlucoseIngestor.swift), which refuses duplicates and writes the rest through `EventLog`. A value typed by hand does not pass through here: [`EntryFormModel`](../Medata/Pages/Entry/EntryFormModel.swift) checks it with `HandEntry.glucose`, and [`EntryServices.write`](../Medata/Pages/Entry/EntryServices.swift) gives it to `EventLog`.
3. **Notice.** [`GlucoseService`](../Packages/MedataKit/Sources/Glucose/GlucoseService.swift) observes the database, so a reading that arrives by any route, hand entry included, takes the same path from here.
4. **Home.** [`HomePage`](../Medata/Pages/Home/HomePage.swift) asks `GlucoseService.current(at:)` and redraws each minute. The rules for "current" and the trend arrow are in [`GlucoseRules`](../Packages/MedataKit/Sources/WidgetShared/GlucoseRules.swift).
5. **Widget.** `GlucoseService` also writes `snapshot.json` to the shared container and asks the system to reload the widgets. [`GlucoseTimelineBuilder`](../MedataWidgets/GlucoseTimeline.swift) reads that file, never the database, and applies the same `GlucoseRules`.
6. **And back.** When a reload is due, a widget may fetch from LibreLinkUp itself, under the same gate. It leaves the points in `widget-fetched.json`, and the app stores them at its next fetch cycle.

The third source, reading the Libre sensor over Bluetooth, is wired in but has no decoder: a paired sensor shows `Cannot read sensor` ([`SensorDecoder.swift`](../Packages/MedataKit/Sources/Glucose/SensorDecoder.swift)).

## Where data lives

| Place | Holds |
| --- | --- |
| `Application Support/Medata/medata.sqlite` | Every record. SQLite, through the GRDB library |
| `Application Support/Medata/meals/<meal id>/` | A meal's photos, depth maps and food masks |
| `Application Support/Medata/developer/` | What developer mode collects; left out of backups |
| `UserDefaults.standard` | Settings, including insulin settings, scheduled doses and quick-add presets |
| Keychain | LibreLinkUp sign-in, the sensor pairing, keys for remote models and USDA FoodData Central |
| App Group container, `glucose/` | `snapshot.json`, `widget-fetched.json` and the request gate: all the app and widgets share, but for the Keychain |

On the Mac, datasets and training runs are in the git-ignored `data/`, and captures copied from the phone are in a *corpus* folder outside the repository.

Two things about the database:

- Each module creates its own tables, and [`Schema.swift`](../Packages/MedataKit/Sources/MedataKit/Schema.swift) lists them. There are no migrations. **A build whose tables differ from the stored ones erases every record, every meal's files and what developer mode collected.** Settings and Keychain entries stay.
- A meal, dose or activity is a row of `event`; a glucose reading is a row of `reading`. What other modules keep about it refers to that row and is deleted with it.

## To change something

The notes say how a part works and what is not obvious in it. Read the ones on the row before editing.

| To change | Start at | Notes |
| --- | --- | --- |
| **The app's frame** | | |
| Text, colours, the Graph's look, a default | [UI_CONFIGURATION.md](UI_CONFIGURATION.md) | [design system](agent-notes/platform-design-system.md) |
| The app icon | [UI_CONFIGURATION.md](UI_CONFIGURATION.md#app-icon) | [design system](agent-notes/platform-design-system.md#app-icon) |
| Tabs, sheets, links | `Navigation/AppRouter.swift`, `Medata/App/RootTabs.swift` | [navigation](agent-notes/platform-navigation.md) |
| Siri, Control Centre, quick actions | `Launchers/`, `MedataWidgets/LauncherControls.swift` | [launchers](agent-notes/platform-launchers.md) |
| The Settings list, Developer, About | `Medata/Pages/Settings/SettingsPage.swift` | [settings](agent-notes/platform-settings.md) |
| Storage, Keychain, logging, start-up | `Platform/`, `Medata/App/AppData.swift` | [services](agent-notes/platform-services.md) |
| The build, lint or test setup | `Makefile`, `Config/scripts/` | [build](agent-notes/platform-build.md), [console lines](agent-notes/platform-console-lines.md) |
| **Records** | | |
| What an event or reading holds | `Records/EventLog.swift` | [event log](agent-notes/records-event-log.md), [design inputs](agent-notes/records-design-inputs.md) |
| Hand entry, its ranges, presets | `Records/HandEntry.swift`, `Medata/Pages/Entry/` | [entry](agent-notes/records-entry.md) |
| The Records list | `Records/Timeline.swift`, `Medata/Pages/Records/` | [timeline](agent-notes/records-timeline.md) |
| The Graph's data | `Records/Graph.swift`, `Medata/Pages/Graph/` | [graph](agent-notes/records-graph.md) |
| Deletion or export | `MedataKit/RecordDeletion.swift`, `MedataKit/ExportArchive.swift` | [deletion](agent-notes/records-deletion.md), [export](agent-notes/records-export.md) |
| **Glucose** | | |
| Current glucose, trend, duplicates; the hold window and target range | `WidgetShared/GlucoseRules.swift`, `Glucose/GlucoseIngestor.swift`; `Glucose/GlucoseSettings.swift` | [rules and ingestion](agent-notes/glucose-rules-ingestion.md) |
| A source, or a new one | `Glucose/GlucoseSource.swift` | [selection](agent-notes/glucose-sources.md), [Health and LibreLinkUp](agent-notes/glucose-health-librelinkup.md), [sensor](agent-notes/glucose-sensor.md) |
| Home's value, the widgets | `Medata/Pages/Home/`, `MedataWidgets/` | [surfaces](agent-notes/glucose-surfaces.md), [log lines](agent-notes/glucose-logging.md) |
| **Dosing** | | |
| The arithmetic | `Dosing/DoseCalculator.swift` | [calculation](agent-notes/dosing-calculation.md) |
| How a suggested dose is read and shown | `Dosing/DoseContextLoader.swift`, `Dosing/SuggestedDoseModel.swift` | [suggested dose](agent-notes/dosing-suggested-dose.md) |
| The insulin sheet | `Dosing/InsulinSheet.swift` | [insulin sheet](agent-notes/dosing-insulin-sheet.md) |
| Insulin settings | `Dosing/InsulinSettings.swift` | [insulin settings](agent-notes/dosing-insulin-settings.md) |
| Scheduled doses, reminders | `Dosing/ScheduledDoses.swift`, `Dosing/Reminders.swift` | [schedules](agent-notes/dosing-schedules.md), [reminders](agent-notes/dosing-reminders.md) |
| Dosing on Home | `Dosing/HomeDosing.swift` | [Home](agent-notes/dosing-home.md) |
| **Voice** | | |
| What can be said, reading a sentence, resolving a request | `Voice/Requests.json`, `Voice/SentenceParser.swift`, `Voice/VoiceResolver.swift` | [requests](agent-notes/voice-requests.md) |
| Dictating a record on the entry sheet; the guide is [VOICE.md](VOICE.md), and what to check on the phone is [VOICE_CHECKS.md](VOICE_CHECKS.md) | `Medata/Pages/Entry/Spoken/`, `Medata/Shared/Dictation/` | [dictation](agent-notes/voice-dictation.md) |
| Writing a spoken record, its line, undo, a quick add from a record | `Medata/App/Voice/VoiceServices.swift`, `Voice/VoiceSettings.swift` | [services](agent-notes/voice-services.md) |
| The tools Siri and the Shortcuts app record through | `Medata/App/Voice/RecordingTools.swift` | [Siri](agent-notes/voice-siri.md) |
| The Voice page of Settings | `Medata/Pages/Settings/Voice/VoiceSettingsPage.swift` | [settings](agent-notes/voice-settings.md) |
| What developer mode keeps of a spoken request, its pull and report | `Training/Spoken/SpokenRequestStore.swift`, `Tools/medata/Sources/MedataTools/Derive/NotesReport.swift` | [kept requests](agent-notes/voice-kept-requests.md) |
| **Estimation** | | |
| The camera page | `Medata/Pages/Capture/`, `Estimation/Capture/` | [capture surface](agent-notes/estimation-capture-surface.md) |
| Finding foods; the food list and models | `Estimation/Segmentation/`, `Estimation/Foods/` | [input, foods, models](agent-notes/estimation-input-foods-models.md) |
| Volume | `Estimation/Volume/StandardVolume.swift` | [volume](agent-notes/estimation-volume.md) |
| Grams, confidence, the result | `Estimation/Pipeline/Estimator.swift` | [estimate](agent-notes/estimation-estimate.md) |
| Review, corrections, meal detail | `Medata/Shared/Components/MealContent.swift` | [review and detail](agent-notes/estimation-review-detail.md) |
| What is stored of a meal | `Estimation/Meal/` | [meal record](agent-notes/estimation-meal-record.md) |
| Remote estimation, the model host | `Estimation/Remote/`, `RemoteEstimation/` | [remote](agent-notes/estimation-remote.md) |
| **Food lookup** | | |
| How a described food is answered; its amount, sources and switches | `FoodLookup/FoodLookupService.swift`, `FoodLookup/FoodSources.swift` | [lookup](agent-notes/lookup.md) |
| An online source, or a new one; the place | `RemoteEstimation/Lookup/`, `RemoteEstimation/PlaceSearch/`; [FOOD_LOOKUP.md](FOOD_LOOKUP.md#add-an-online-source) | [lookup](agent-notes/lookup.md#online-sources) |
| A serving's weight | `Tools/food_db/sources/servings.csv`; [FOOD_LOOKUP.md](FOOD_LOOKUP.md#add-a-serving) | [input, foods, models](agent-notes/estimation-input-foods-models.md) |
| The Food lookup page of Settings | `Medata/Pages/Settings/FoodLookup/` | [settings](agent-notes/platform-settings.md#food-lookup-foodlookupfoodlookupsettingspageswift) |
| How a found food and its working read | `Medata/Shared/Components/FoodAnswerRow.swift`, `Medata/Shared/Formatters/MealText.swift` | [lookup](agent-notes/lookup.md#shown) |
| **Training, on the phone** | | |
| What is kept of each attempt | `Training/Attempt/`, `Training/Bundles/`, `Training/Log/` | [attempts](agent-notes/training-attempts.md), [bundles](agent-notes/training-bundles.md), [tables and weighed records](agent-notes/training-record.md), [log lines](agent-notes/training-logging.md) |
| Developer notes; handing files to the Mac | `Training/Notes/`, `Training/Outbox/` | [notes](agent-notes/training-notes.md), [outbox](agent-notes/training-outbox.md) |
| Nothing yet: check an estimate on the phone or against a scale | [CHECKING_ESTIMATES.md](CHECKING_ESTIMATES.md) | [trial copy](agent-notes/training-trial-copy.md), [weighed records](agent-notes/training-record.md) |
| How accuracy is scored | `Training/Benchmark/` | [benchmark](agent-notes/training-benchmark.md) |
| **Training, on the Mac** | | |
| A `medata` command | `Tools/medata/Sources/MedataTools/` | [the tool](agent-notes/training-medata-tool.md), [corpus and pull](agent-notes/training-corpus.md), [replay](agent-notes/training-replay.md), [benchmark](agent-notes/training-mac-benchmark.md), [derive](agent-notes/training-derive.md), [scale threshold](agent-notes/training-scale-threshold.md), [remote scoring](agent-notes/training-remote-score.md), [estimate order](agent-notes/training-order.md) |
| Trying a model on the phone | `PhoneRun/`, `Tools/PhoneRunner/`, `Tools/medata/Sources/MedataTools/PhoneRun/` | [phone runner](agent-notes/training-phone-runner.md) |
| Testing the whole app on the phone | `Config/scripts/test-phone.sh`, `Medata/App/DebugCapture.swift` | [trial copy](agent-notes/training-trial-copy.md) |
| Datasets | `Tools/datasets/` | [datasets](agent-notes/training-datasets.md) |
| The segmenter | `Tools/segmenter/`; the steps are in [MODEL_TRAINING.md](MODEL_TRAINING.md) | [data](agent-notes/training-segmenter-data.md), [trainer](agent-notes/training-segmenter-trainer.md), [export and bundling](agent-notes/training-segmenter-export.md) |
| The shape models, and the Mac serving them to the phone | `Tools/shape/`, `Tools/host/serve.py` | [pairs](agent-notes/training-shape-pairs.md), [trainer](agent-notes/training-shape-trainer.md), [export](agent-notes/training-shape-export.md), [model host](agent-notes/training-host.md) |
| Calibration of grams | `Tools/calibration/fit.py` | [calibration](agent-notes/training-calibration.md) |
| **How the work is done** | | |
| Anything, for the first time | [SWIFT_PRIMER.md](SWIFT_PRIMER.md#one-change-by-hand) | |
| What reaches the phone, and going back | [RELEASE.md](RELEASE.md) | [build](agent-notes/platform-build.md) |
| Trying a build in the second copy, Medata Trial | [TRIAL_COPY.md](TRIAL_COPY.md) | [build](agent-notes/platform-build.md#the-trial-copy), [trial copy](agent-notes/training-trial-copy.md) |
| A spec | [specs/README.md](../specs/README.md) | [spec structure](agent-notes/specs-structure.md), [evidence from the earlier app](agent-notes/research-branch-evidence.md) |
| A training run | [RUNBOOK.md](RUNBOOK.md) | [trainer](agent-notes/training-segmenter-trainer.md) |

A path that starts with a module's name is under `Packages/MedataKit/Sources/`, and its tests are under `Packages/MedataKit/Tests/<module>Tests/`.

## Reading the source

- A number in a comment, such as `(glucose 5.3)`, is a requirement in that spec's `requirements.md`; with no spec named it is the file's own area. `Q17` or `Decision 6` is an entry in that spec's `decision_log.md`.
- `MEDATA_SEED`, `MEDATA_NOW` and other `MEDATA_` launch variables put a Debug build into a known state for the UI tests, and are as useful by hand ([an example](SWIFT_PRIMER.md#8-look-at-it)). They are read in `Medata/App/`, mostly in the files named `Debug…`.
- To build and run, go to [QUICKSTART.md](QUICKSTART.md).
