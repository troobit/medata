# Voice: dictating on the entry sheet

The microphone in the entry sheet's toolbar hears one sentence and opens the form of the record in it, or a list where there are several. Nothing is stored until the form's own save. The rules are [voice 6](../../specs/voice/requirements.md) and the design's [Dictation on the entry sheet](../../specs/voice/design.md#dictation-on-the-entry-sheet); what the user sees is in [VOICE.md](../VOICE.md). `Q` numbers are rows of the voice [decision log](../../specs/voice/decision_log.md). What a sentence means is in [voice-requests.md](voice-requests.md).

- Hearing: `Medata/Shared/Dictation/`, shared with the note sheet ([training-notes.md](training-notes.md#dictation)).
- The model, the food rows and the list: `Medata/Pages/Entry/Spoken/`. The page that puts them together: `Medata/Pages/Entry/EntryPage.swift`.
- Tests: `DictationTests`, `SpokenEntryModelTests` and `SpokenFormTests` in `MedataTests`; `DictationTests` in `MedataUITests`.

## Hearing

- `Dictation.start(pause:heard:)` starts counting at the first piece heard and again at each one after. `SpeechTranscription` gives a phrase only once it is settled, so the two seconds include however long the system takes to settle it. `SpokenEntryModel.pause` is the value to change if it cuts a slow sentence.
- `Dictation.ended()` returns however listening ends, which is how the model hears of the pause.

## Opened listening

- `medata://speak`, the Speak control, quick action and intent open `Destination.speak`. `AppRouter.listens` is then true until `EntryPage` takes it with `takeListens()`, or the sheet closes. A sheet open in carbohydrate mode starts to listen as it is; any other surface that holds work keeps Speak waiting until it closes.
- An intent opens its destination twice (the scene's handler, then `perform()`), so `SpokenEntryModel.listen()` starts only from idle, where `toggle()` would stop it again.
- Where there can be no dictation the page's alert says why.
- `SpeakTests`: a cold start by the quick action or the intent is the system's launch, without the test's variables, so it is checked by the request for the microphone.

## From sentence to form

- `SpokenEntryModel` writes nothing. An `Item` is one record of the sentence; `EntryConfiguration.opened(on:_:)` gives the form's configuration for it. The form is made again for each new item (`.id`), so what was typed for the last sentence does not reach the next.
- The item keeps the request without its time, and the time apart (Q41).
- A new choice or amount reaches the form through `EntryFormModel.take(_:)`. A field follows it only while it equals the `NumberEntry` the item filled in. One the user typed in differs, even with the same digits, and is kept.
- The wheel calls `choose` from its binding's `set`, and `choose` returns the item its form and suggested dose take. None of it goes through `onChange`: a turning wheel sets several weights in one frame, and SwiftUI then drops calls of `onChange`, the last included, which would save the figures of a weight the wheel only passed.
- `choosing` holds the last choice asked for each item, so an earlier one that comes back late changes nothing.
- `EntryServices.afterSpokenSave` runs for each record stored, and `EntryPage` wraps it to tell the model. What the model has not been told of as it closes goes to `afterSpokenLeft`.
- In the list each record has its own form model. Where a write throws, the stored rows leave the list, and the next press writes the rest.

## On screen

- The wheel holds its own position (Q47). Bound to the item's amount, it is set back between a turn and the new figures: a UI test that asked for 50 g ended at 60 g.
- An alert on a view inside a `ToolbarItem` closes the sheet with it a moment after it appears. The alert for no dictation is therefore on the page.
- The sentence is in `safeAreaBar(edge: .top)`, which blurs the rows that scroll beneath it. `safeAreaInset` does not.
- The control's identifier is `DictateControl`, because the system keyboard has a button named `Dictate`.
- Other identifiers: `SpokenSentence`, `SpokenFood`, `SpokenFoodSource`, `SpokenAmount`, `SpokenChoice.<n>` (a button, not a text), `SpokenWords`, `SpokenUnreadTime`, and `EntryPage.spoken` for the list.

## Debug launch environment

- `MEDATA_DICTATION`: the words heard at each tap of the microphone. Listening then ends by itself after the pause.
- `MEDATA_LOOKUP`: a JSON list of foods, as `[{"for": "muffin", "food": "Muffin", "carbs": 48, "protein": 6, "fat": 13, "grams": 100}]`. `for` is the food asked for, the figures are per 100 g and `grams` is the usual serving; without it the weight is asked for. Two entries with one `for` are a choice. `"kind": "quickAdd"` finds the quick add of that name.
- The app has no lookup of its own, so without `MEDATA_LOOKUP` every food needs its carbohydrate typed.
- `voice.settings` is stored as data. A UI test sets it with the launch argument `-voice.settings` and the JSON in hexadecimal between `<` and `>`.
- `resetAuthorizationStatus(for:)` ends a running app, so call it before `launch`.
