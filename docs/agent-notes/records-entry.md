# Records: hand entry, presets and the entry sheet

The entry sheet is where the user types a record: carbohydrate, insulin, glucose or activity, with presets for food eaten often. The same form edits a stored record. Package sources are in `Packages/MedataKit/Sources/Records/` (`HandEntry.swift`, `NumberEntry.swift`, `Presets.swift`, `EventText.swift`); the sheet is in `Medata/Pages/Entry/`, with `NumberField` and `CarbohydrateAmountForm` in `Medata/Shared/Components/`. The rules are [records 2 to 8](../../specs/records/requirements.md#2-entry-sheet).

Numbers such as 2.3 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/records/decision_log.md).

## HandEntry

- The one place ranges are checked. Each function takes a last argument `now` (default `.now`) and refuses a time later than it, so a test can name the present moment.
- Each range is a named constant: `carbs`, `macro` (protein and fat), `alcoholTenths`, `units`, `glucoseTenths`, `minutes`. A one-decimal range is in tenths, as `NumberEntry` holds the value, and `inTenths` turns it back into the `Double` range the check uses (`1...300` is exactly `0.1...30.0`). Every form's `NumberEntry.maximum` is the range's `upperBound`, and `EventLog.longestActivity` is `minutes.upperBound`, so no number is written twice.
- `intake` takes 0 g of carbohydrate where protein or fat is above 0 g, or where there is alcohol, so cheese or a spirit is an intake. 0 g with only zeros beside it is refused, as it records nothing. `carbs` is the range without them, 1 to 999, and `Presets.validated` checks through `intake`.
- `InsulinKind` (`bolus`, `basal`) is defined here, and `Dosing`, which depends on `Records`, uses it.
- `HandEntry.edit(_:to:)` puts a draft's values on a stored `Event` or `Reading` for `EventLog.update`. For an intake it replaces `protein_g`, `fat_g` and `alcohol_std` (an absent one is removed) and keeps every other `detail` key. For insulin it takes the draft's `product` only when the kind changed, and removes the name when the new kind has none; the form always passes the name for the kind it holds.
- `event.protein`, `event.fat`, `event.alcohol` and `event.product` read the typed keys. The draft's `mark` is ignored on an edit, since `update` cannot change it.
- `IntakeKey` names two `detail` keys an intake may hold beside hand entry's: `food`, its name, read by `event.food`, and `spoken`. Voice writes them ([voice-requests.md](voice-requests.md#the-draft-and-the-line-said)); `edit` keeps them, as it keeps every key but its own three.
- `lastManualActivityKind` gives `walk` when the newest manual activity has a kind this build does not know.

## NumberEntry and NumberField

- `NumberEntry` holds the value in the smallest unit (`scaled`), and a private flag for "still the prefilled value". The flag is part of `==`, so a field typed back to its opening digits still differs from a prefilled opening state.
- `NumberField` is a whole row: title, the entry's text, a 4-point-wide `TextField` with clear text, and the unit. The caret of that field is the focus cue. A tap anywhere on the row focuses it.
- The `TextField` starts holding 256 zero-width spaces and is never written to while it has focus. Each key is read from how the text changed: digits added at the end are typed, each character removed is a delete. The text is put back to the 256 spaces when focus leaves.
- Why 256 and not one space put back after every key: a key that arrives before the reset reaches the `UITextField` is misread (a digit after a delete becomes a second delete).
- In XCUITest the field is `textFields["EntryField.<name>"]`, its label the row's title and its value the entry's text. Tests press `app.keyboards.keys["6"]` and `keys["Delete"]`; `typeText` also works once the field is tapped.

## Presets

- One JSON array, stored as a string, under `records.presets`. `stored()` writes `Presets.starting` when the key is absent; `save` on a fresh store therefore adds to the starting three.
- The starting presets have fixed identities (`…0001` to `…0003`).
- `Presets.validated(_:)` returns the preset with its name trimmed; `save` stores that.
- `changes()` is `UserDefaults.changes(of:)` (`Platform/DefaultsChanges.swift`), which listens to `UserDefaults.didChangeNotification` for its `UserDefaults` and passes on only a change of the one key, so any `Presets` over the same store announces to all. It compares the stored string, so a write of the same text announces nothing.
- `UserDefaults` is not `Sendable`; `Presets` holds it `nonisolated(unsafe)`.
- `en_IE` ordering puts `🥣 Weetbix` before `A pint`.
- `ExportSetting` is in `Platform`, not `MedataKit`, because `Records`, dosing and glucose each supply rows and none can import `MedataKit`.

## The entry sheet

- `EntryServices` (database, `EventLog`, `Presets`, dosing's `DoseContextLoader` and `ScheduledDoseStore`, `now`, `product`, `afterCarbohydrateSave`, `ask`, `spoken`, `afterSpokenSave`) is made in `MedataApp` and passed to `RootTabs`, which builds `EntryConfiguration(mode:carrying:)` from the router and dosing's `EntryPrefill`. `RootTabs` sets `afterCarbohydrateSave`, `ask` and `afterSpokenSave` on the copy it gives the entry sheet; the copies Records and the Graph edit through leave them empty. What dosing adds to the insulin form is in [dosing-insulin-sheet.md](dosing-insulin-sheet.md).
- A new event is stored with `EntryFormModel.newID`, decided when the form is made; why is in [dosing-suggested-dose.md](dosing-suggested-dose.md).
- `EntryFormModel<Fields>` is one model for the four forms; an extension per `Fields` type (`CarbohydrateAmount`, `InsulinFields`, `NumberEntry` for glucose, `ActivityFields`) gives the initialiser that fills it and the closure that builds its draft. `draft` is nil while `HandEntry` refuses the values, which is what disables the save control.
- The form views make their model in `init` with `State(initialValue:)`, so a model is built and thrown away at each parent render. Nothing in a model's initialiser may read the database; the activity form reads the last kind in `.task` (`openOnLastKind`).
- `EntryForm` is the shared scaffold: the rows, the time row, and the save controls in `safeAreaInset(edge: .bottom)`, which keeps them above the number pad.
- `EntryForm` takes an optional `save` for a form that writes more than its own record (insulin); `EntryFormModel.save(_:)` runs that write with the form's values and time.
- After a write returns, `EntryServices.finish` first reports that the form holds no work and then hands a new intake to `afterCarbohydrateSave`, in that order, so a link dosing opens is not deferred.
- `Save and add preset` checks the name before it writes anything; the alert's `Save` is disabled for a name that is not a preset's. The intake is written first and the preset after its commit.
- The carbohydrate amount form focuses its carbohydrate field as it appears, which is what makes a typed entry "digits + 1".
- Identifiers: each form's `List` is `EntryPage.<mode>` (`intake`, `carbohydrate`, `insulin`, `glucose`, `activity`), a collection view; `EntryModeMenu`, `EntrySave`, `EntrySaveAndAddPreset`, `EntryTime`, `Preset.<name>`, `EntryDictate`, `EntryHeard`, `EnterAmount`, `PresetsEdit`, `PresetsAdd`, `PresetEditorPage`, `PresetName`, `PresetSave`. `MedataUITests/Destinations.swift` has `entryPage` and `entryPage(_:)`.
- The sheet has a microphone on every new entry, and a form can open on a dictated record (`EntryConfiguration(spoken:heard:)`) in place of its usual opening value: [voice-dictation.md](voice-dictation.md). For that, `InsulinFields.kind` is optional (nil only on a dictated dose with no kind said), `CarbohydrateAmount` carries the dictated intake, and the rows of the insulin and activity forms are views of their own (`InsulinRows`, `ActivityRows`) that the several-records list shows too. `EntryTimeRows` is a form's time row with the words of a dictated time that was not taken.
- `EntryServices.stored(_:)` reads back the dose `InsulinDoseSaver` stored, which returns no identity; voice and a dictated dose use it.
- The editor (`EntryConfiguration(editing:)`) is presented by the Records page ([records-timeline.md](records-timeline.md)); its UI tests are in `MedataUITests/RecordsTests`.
- `xcrun simctl openurl` shows an `Open in "Medata"?` prompt; `XCUIDevice.shared.system.open` does not. To look at a screen, write `app.screenshot().pngRepresentation` to `/tmp` from a UI test for the moment.

## Tests

- `MedataTests/EntryFixture` gives each test a `Storage` in a temporary directory, a `Presets` over its own suite and a clock it can move. `breakWrites()` closes the database, which makes every later write throw.
- The app imports GRDB without a package dependency of its own, as it does `Platform`.
