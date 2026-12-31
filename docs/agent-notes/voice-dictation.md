# Voice: dictation on the entry sheet

The entry sheet has a microphone. A sentence spoken into it becomes the form of the record it describes, filled in, and nothing is written until the form's own save is tapped. Hearing is in `Medata/Shared/Dictation/`, shared with the note sheet ([training-notes.md](training-notes.md#dictation)); what is new for the sheet is in `Medata/Pages/Entry/Spoken/`. Spec: [specs/voice](../../specs/voice/design.md#dictation-on-the-entry-sheet). How it looks to the person using it is in [VOICE.md](../VOICE.md).

Numbers such as 6.2 below are criteria of the voice spec, and `Q` numbers rows of its [decision log](../../specs/voice/decision_log.md).

## From the microphone to a form

1. `EntryPage` asks `EntryServices.spoken` for a `SpokenEntryModel` as it appears, never for the editor of a stored record. `MedataApp.entry(over:)` supplies the closure: a `Dictation` over the system's transcription, `SentenceParser`, and the app's one `VoiceResolver`, the one Siri's tools use.
2. `toggle` starts `Dictation` with a pause of two seconds (`SpokenEntryModel.pause`), and a second `toggle` or the pause ends it. The model waits on `Dictation.ended()` and then understands.
3. `SentenceParser.parse` cuts the sentence into parts, and each part is resolved by `VoiceResolver.resolve`. Each becomes an `Item`: its words, the request, and the `Resolution` (complete, or the one value it needs). Words that are no request are an item with neither. A dose's request is given `VoiceResolver.kind(said:)` before it is resolved, so with the switch on a dose that still lacks its units (`70 units`) opens with bolus selected, as 1.5 asks; `resolve` reports the units first and would not say.
4. The page shows one item as the form of its mode, several as `SpokenList`.

- **Foods said together** (`rice and peas`) come from the parser as one phrase. Where the lookup has nothing for it, the model looks its parts up singly and gives an item for each, with the place and time of the whole.
- **A time later than now** would make `resolve` report only `needs(.time)`. The model resolves the request again without the time, so the form still fills, and keeps the words in `Item.timeNotTaken`; the time row stays at the present with the words beneath it (Q54).
- **`Item.time` is read apart from the resolution**, by `VoiceResolver.time(of:)`. `resolve` gives no time with a `needs`, and a dose whose kind is chosen on the sheet must still be stored at the time said (Q53).
- **`choose`** resolves one item again with the food or quick add picked, and keeps the item's identity.
- `understand` gives up if the state changed while the lookup was being asked (`clear`, or listening again).

## Speak

- `EntryPage` reads `AppRouter.takeListens()` as it appears and whenever `listens` changes, and calls `SpokenEntryModel.listen()`, which starts the microphone as a tap does and changes nothing while it already listens or resolves (10.3). The router is an optional environment value, so a page shown without one never listens by itself.
- `MedataUITests/SpeakTests` opens Speak by its link, its quick action and its intent, cold and warm. A Debug build keeps the text of `MEDATA_DICTATION` in `UserDefaults` (`debug.dictation`) at launch, so the launch from the Home Screen, which a test cannot give a variable, hears it too. `MEDATA_RESET_DEFAULTS` removes it.

## How a form opens on an item

`EntryConfiguration(spoken:heard:)` gives the mode, the time said, the item and the sentence; it is nil for words that are no request. Each form model's initialiser reads `configuration.spoken` where it would read the record being edited.

- **Insulin.** `InsulinFields.kind` is optional, and nil only for a dictated dose whose kind was not said: the segmented control then has nothing selected and the draft throws, which disables the save. Units outside 1 to 60 are an empty field. `InsulinFormModel.fill` does nothing for a dictated dose, so the units are never replaced by a suggested value, the source line is `U`, and the dose is saved with no calculation snapshot.
- **Carbohydrate.** `CarbohydrateAmount` carries `spoken` (the resolution) and `phrase` (the words of the food); the extensions that use them are in `Spoken/FoodRows.swift`. The draft of a dictated intake is `Understood.draft` of the fields' figures with the name, mark, match and words of what was dictated, so the stored record is the one Siri writes for the same values (Q56).
- **Glucose and activity** open on the value, kind and minutes said. `openOnLastKind` does nothing for a dictated activity.
- **No number pad.** A dictated form does not focus its first field, so the record can be read whole (Q58).
- **`EntryFormModel.isSpoken`** is true where the form opened on an item; `timeNotTaken` feeds `EntryTimeRows`.

## The food rows

`FoodRows` goes above the amount form's fields, and shows by the resolution:

| Resolution | Rows |
| --- | --- |
| Complete, with a match | The food over its source, with `usual serving` where no amount was said; the wheel, where the match has a weight |
| Complete, a quick add | The name over `Quick add` |
| `needs(.amount)` | The food over its source and `4.7 g carbohydrate in 100 g`; the wheel with `–` chosen |
| `needs(.whichFood)`, `needs(.whichQuickAdd)` | `Which one?` and a row for each, none chosen (`Fruit scone, 80 g: 42 g`; `A pint, 17 g`) |
| `needs(.carbohydrate)` | The words over `No source has it` |

- **The wheel** holds every 5 g from 5 to 1,000 and the matched weight (Q22). `CarbohydrateAmount.weigh` puts the grams in the match's amount as stated, scales its servings by the same proportion, and takes `SpokenIntake(of:)` of that match, so the figures are the match's own and no arithmetic on a food is done here (Q57).
- **The tie.** `take(_:)` moves a field to the new figure only while it equals the figure it was given. `NumberEntry`'s equality includes "still the prefilled value", so a field typed in no longer follows, even typed back to the same digits (Q56). A choice arrives the same way: the page hands the form the item's new resolution through `onChange`.
- **`FoodAnswerRow`** of the lookup takes the place of the first row once the lookup's branch is merged ([tasks-after-lookup.md](../../specs/voice/tasks-after-lookup.md)).

## Several records

`SpokenListModel` makes each item's form model, the same types the single forms use, and `SpokenList` shows a section for each, headed by its words: the form's rows (`InsulinRows`, `ActivityRows`, `FoodRows` with `CarbohydrateAmountForm`) and `EntryTimeRows`.

- `save` runs each form's own save in the order said and removes each entry as it is written. A throw leaves the rest, and the next save writes only those.
- The save is disabled while any form cannot be saved. Words that are no request are a section saying `Not understood`, left out of the count and the save.
- Intakes go to `afterCarbohydrateSave` after the last write, so a dose said in the same sentence is stored before dosing decides whether to offer one (Q55).

## After the save

`EntryFormModel.save` calls `noteSpoken`, which gives `EntryServices.afterSpokenSave` the stored record and `Heard(route: .dictation, received: ["text": <the sentence>])`. `RootTabs` sets that closure to `VoiceServices.noted` ([voice-services.md](voice-services.md#undo-and-the-journal)). The insulin form's saver returns no identity, so `InsulinFormModel.save` reads the dose back with `EntryServices.stored(_:)` first. A dictated intake still goes to `afterCarbohydrateSave`.

## What is not obvious

- The page keeps the router's mode in step: one item calls `setMode` with its mode, so the mode menu's title is right. The form shown is the item's, whatever the mode.
- A choice from the mode menu calls `clear`: the record is then typed (Q61).
- The form of one item is keyed by the item's identity, so a second sentence builds a new form.
- A dictated form that has not been changed holds no work for the router (platform 6.10): closing the sheet or a link to another mode drops it.
- Where dictation is unavailable the notice shows above the form and the toolbar has no microphone (Q60).
- With no lookup in the app, every food said ends at `No source has it` with an empty carbohydrate field (2.4).
- Identifiers: `EntryDictate` (the microphone), `EntryHeard` (the sentence), `SpokenFood`, `SpokenGrams` (the wheel), `SpokenChoice`, `SpokenNotUnderstood`, `EntryTimeNotTaken`, and the list `EntryPage.spoken`, whose save is `EntrySave`.

## Debug variables

Read in `Medata/App/DebugVoice.swift` and `DebugSources.swift`, in a Debug build only:

| Variable | Gives |
| --- | --- |
| `MEDATA_DICTATION` | The text the microphone hears as soon as it listens. Sentences separated by a vertical bar are heard one at each listening, the last again after that. `none` is a phone with no speech language |
| `MEDATA_LOOKUP` | Fixed lookup answers: a JSON list of `{ "food", "matches" }`. A match is `{ "food", "source", "kind", "per100", "protein", "fat", "serving" }`, in grams for 100 g, with the weight of a usual serving. One match answers, several are a choice, a food not listed has no source; `"kind": "quickAdd"` makes the match a quick add's name |
| `MEDATA_VOICE_SETTINGS` | The voice settings as stored, such as `{"bolusWhenNoKind":true}` |

The simulator transcribes no language, so the microphone there needs `MEDATA_DICTATION`.

## Tests

- `MedataTests/DictationTests`: the pause. `DictationFixture.swift` has `SaidTranscriber`, which hears what the test says, `MovedClock`, which stands still until moved, and `wait(for:until:)`.
- `MedataTests/SpokenEntryModelTests`: the model, with `NamedLookup`, which answers by the food's words and can hold its answers back.
- `MedataTests/SpokenFormTests`: each form opened on an item, the wheel's arithmetic, the tie, the drafts, and the list.
- `MedataTests/VoiceServicesTests`: a record saved from dictation is in `voice.recorded`, kept, and undone by voice.
- `MedataUITests/DictationTests`: the sheet itself. An intake just saved can open the insulin mode (dosing 8.6), so those tests wait for the stored row, not for the sheet to close.
