# Voice

How to record by speaking: to Siri, by a shortcut of your own, or on the entry sheet. What voice must do is in its [spec](../specs/voice/requirements.md); how the code does it is in the notes on [Siri](agent-notes/voice-siri.md) and on [dictation](agent-notes/voice-dictation.md). What to try on the phone, in order, is in [VOICE_CHECKS.md](VOICE_CHECKS.md).

This build has no food lookup. A food said, a quick add's name included, is answered as a food no source has: its carbohydrate is asked for, and the record keeps the words and the name ([A food](#a-food)).

## Asking Siri

Siri needs iOS 27.3 with Apple Intelligence, and a build put on the phone from Xcode. With Medata on screen, say the request with no app name. A request is recorded at once, and Siri says what was recorded and shows its card.

| Say | Siri says |
| --- | --- |
| `add 4 units bolus`, `12 units basal twenty minutes ago` | `4 units bolus, 14:05` |
| `add 4 units` | `Bolus or basal?`, then the line. With `Bolus when no kind is said` on, it is a bolus and nothing is asked |
| `add 40 grams of carbs` | `40 g carbohydrate, 14:05` |
| `glucose 6.4` | `6.4 mmol/L, 14:05` |
| `30 minutes of cycling`, `record a swim` | `Cycle, 30 min, 14:05`; `Swim, 14:05` |
| `record a muffin`, `a pint` | `No source has muffin.`, then `How many grams of carbohydrate?`. The figure you answer is recorded under the food's name, and Siri says `48 g carbohydrate, 14:05`. With a lookup, Siri says the food, its weight, its carbohydrate and its source, and a quick add's name gives `A pint: 17 g carbohydrate, quick add` |
| `undo the last record` | `Removed: 4 units bolus, 14:05`, or `Nothing to undo.` It reaches back through the last twenty records made by voice, dictated ones included |
| `save that as a quick add` | `Saved: Muffin, 48 g carbohydrate`, from the last meal or intake; `What should it be called?` where it has no name |
| `capture`, `log dose`, `speak` | Nothing; Medata opens on the camera, the insulin form, or the entry sheet listening |

- Only one value is ever asked for at a time, and nothing is recorded until it is given. A time later than now, or one not understood, is asked for with `When was it?`.
- A dose is whole units from 1 to 60. Siri asks again for a number outside that, and for a reading outside 1.0 to 30.0.
- Where nothing could be written, Siri says `Nothing was recorded.` and shows no card.
- A dose taken early that could be a scheduled one is asked about under its line: `12 units basal, 19:10. Is this your 19:30 basal?`, `Yes` or `No`.

### The card

The card is the record's line over a row of buttons:

- **`Undo`** removes that record. The card then reads `Removed` and has no buttons.
- **`Adjust`** opens Medata on **Records** with the record's editor up. If a sheet is already open in Medata, the editor opens when it is closed.
- **`Save as quick-add`**, on an intake only, saves it under its name in the one tap, or asks `What should it be called?`.

### From anywhere else

Away from Medata, Siri does not pass a request on without the app's name. Two ways round it:

- **A shortcut of your own** runs one of Medata's actions by the name you give it ([Voice settings](#voice-settings) shows the steps). The actions are `Add insulin dose`, `Record food`, `Add carbohydrate`, `Record glucose`, `Record activity`, `Undo last record` and `Save quick add`.
- **Speak** opens the entry sheet already listening, so a record needs no touch but its save. It is an app-icon quick action (hold Medata's icon), a control for Control Centre and the Lock Screen, and an App Shortcut the Action button can be set to. The link `medata://speak` does the same.

## Dictating on the entry sheet

Open the entry sheet in any mode (Home's `Carbohydrate`, `Insulin`, `Glucose` or `Activity`) and tap the microphone at the top right. The first use asks for the microphone and for speech recognition. Speech is turned into text on the phone, and no audio is kept.

1. **Speak.** The words appear at the top of the sheet as they are heard, under `Listening…` at first. Stop by tapping the control again, or just stop speaking: two seconds of silence ends it.
2. **Check.** The sheet moves to the form of what you said, filled in, with your sentence still at the top. The number pad stays down so the whole record shows. Nothing is recorded yet.
3. **Save** with the form's own button, which names what it writes (`Save 4 U bolus`), or change any value first as on a typed entry.

Tap the microphone again to say it over: what was understood before goes. Choosing a mode from the menu at the top also drops it, and gives the empty form of that mode.

### What can be said

| Say | The sheet shows |
| --- | --- |
| `4 units bolus`, `12 units basal twenty minutes ago` | The insulin form with the units and kind said, and `U` beneath the units. The dose is saved with no calculation |
| `4 units` | The units, with neither `Bolus` nor `Basal` selected and the save disabled until one is tapped. With `Bolus when no kind is said` on, bolus is selected |
| `40 grams of carbs` | The amount form with 40 g |
| `glucose 6.4`, `blood sugar 5.8` | The glucose form |
| `30 minutes of cycling`, `walked for 2 hours`, `a swim` | The activity form |
| `a muffin`, `150 grams of rice`, `a pint` | The amount form for that food (below) |
| `a muffin and 4 units bolus` | A list of both (below) |

A time can end any of them: `twenty minutes ago`, `an hour ago`, `at 14:05`, `at half one`. The time row then shows it. A time later than now is not taken: the row stays at the present and says so beneath (`“at 23:00” is not a time before now`).

### A food

Every food, and a quick add's name, opens the amount form with the words over `No source has it` and an empty carbohydrate field: type the figure and save. The record keeps the words and the name.

With a lookup, the rows above the fields are:

- **The food and its source** (`Muffin`, `CoFID 2021 · usual serving`). `usual serving` shows where you gave no amount.
- **A wheel of its weight**, in steps of 5 g and starting on the weight matched. Turning it changes carbohydrate, protein and fat together. A field you have typed in keeps what you typed.
- **`Which one?`** where several foods match, each on a row with its weight and carbohydrate (`Fruit scone, 80 g: 42 g`). Carbohydrate stays empty until one is tapped.
- Where the food has no usual serving, its carbohydrate in 100 g and the wheel on `–`. Carbohydrate stays empty until a weight is chosen.
- **A quick add's name** (`a pint`): its values under its name and `Quick add`. It is saved as a tap on the quick add saves it.

### Several records in one sentence

`a muffin and 4 units bolus` gives one list, with a section for each record headed by its words and holding that record's fields and its time. One button, `Save 2 records`, saves them in the order said. It is disabled while any record has an empty field.

### What was not understood

- A value that was not said or cannot be right (no kind, `70 units`, `four and a half units`) is an empty field, and the save is disabled until it is filled.
- Words that are no record at all show in the list as a section saying `Not understood`, and are not saved. Where nothing in the sentence is a record, the form stays as it was, under the sentence and `Not understood`.

### Where there is no dictation

If the microphone or speech recognition is refused, or the phone has no English speech language, the reason shows at the top of the sheet in place of the sentence (with `Open Settings` where access was refused) and the microphone is not shown. Typing works as ever.

### Afterwards

A record saved from dictation is edited and deleted in Records like any other. With developer mode on, the sentence is kept with what was recorded ([kept requests](agent-notes/voice-kept-requests.md)).

## Saving a record as a quick add

Any meal or intake in **Records** can be kept as a quick add, whenever it was recorded.

1. Swipe its row to the right. `Save as quick-add` shows at the row's left edge; nothing happens until it is tapped.
2. Tap it. An alert titled `Save as quick-add` asks for the name alone, already filled in where the record has one: a dictated food's or quick add's name, or for a meal its first two foods joined by ` + `, with ` +N` for N more (`White rice + Chicken +2`).
3. Tap `Save`. The quick add is in the carbohydrate form's list from then on.

- A record with no name (a figure typed by hand, a tapped quick add) opens the alert empty, with `Save` disabled until a name of 1 to 40 characters is typed.
- An intake gives its carbohydrate, protein, fat and alcohol. A meal gives the total its row shows, with no protein or fat.
- The quick add is a copy: changing or deleting the record later leaves it as it is, and the record is not changed.
- The swipe is not offered in `Select`, on a dose, a reading or an activity, or on a meal with no total or one outside 1 to 999 g.

## Voice settings

**Settings > Voice** is one list of two sections.

- **`Bolus when no kind is said`**, a switch, off until you turn it on. Beneath it: `While on, a spoken dose with no kind is recorded as a bolus. A kind that is said is always the one recorded.` With it on, `4 units` dictated on the entry sheet shows `Bolus` selected; `4 units basal` is basal either way.
- **`Shortcuts`**: three rows, `Quick dose`, `Quick food` and `Quick reading`, over `A shortcut records from anywhere, with Medata closed. Each of these shows how to make one.` Each row opens a page with that title and five numbered steps:

  1. `Open the Shortcuts app and tap + to make a new shortcut.`
  2. `Search the actions for Medata and add “Add insulin dose”.` (`Record food`, `Record glucose`)
  3. `In the action, tap Units and choose Ask Each Time.` (`Food`, `Value`)
  4. `Name the shortcut with the words you will say, such as “Quick dose”.`
  5. `Say that name to Siri. It asks for that value alone: “How many units?”, “4”.` (`“What did you have?”, “a muffin”`; `“What was the reading?”, “6.4”`)

  The dose's page ends with what happens to the kind: `With no kind set in the action, the dose follows “Bolus when no kind is said”: a bolus while it is on, and asked for while it is off.`

## Checking Siri against the script

`make test-siri DEVICE=<the phone>` says every one-record example of [`Requests.json`](../Packages/MedataKit/Sources/Voice/Requests.json) to Siri, three times over, against the trial copy of the app (`Medata Trial`), so no record of yours is written. For each request that fails it prints one line beginning `SIRI SCRIPT FAILED:` with the case and which of four things happened: no tool was called, another tool was, other values were given, or the response lacked the record's line. A value that should be empty and was filled in, such as a kind for `add 4 units`, is `other values were given`. The phone needs UI automation enabled in its Developer settings. Siri evaluations do not run in the simulator.

## Trying it in the simulator

The simulator transcribes no speech and has no Siri tools. A Debug build hears a fixed sentence from `MEDATA_DICTATION` and looks foods up in `MEDATA_LOOKUP` ([the variables](agent-notes/voice-dictation.md#debug-variables)). `MedataUITests/DictationTests` shows both in use.
