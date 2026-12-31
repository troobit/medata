# Recording by voice

There are two ways to record by speaking: ask [Siri](#ask-siri), which stores the record at once, or [dictate](#dictate-a-record) on the entry sheet, which stores nothing until you save.

## Ask Siri

With Medata on screen, say the request to Siri without the app's name. From anywhere else use [a shortcut](#shortcuts-for-siri), or name Medata in the request. Siri needs iOS 27.3 with Apple Intelligence.

| Say | Recorded |
| --- | --- |
| `Add 4 units bolus` | `4 units bolus, 14:05` |
| `12 units basal twenty minutes ago` | `12 units basal, 13:45` |
| `Add 40 grams of carbs` | `40 g carbohydrate, 14:05` |
| `Record glucose 6.4` | `6.4 mmol/L, 14:05` |
| `Record a 30 minute walk` | `Walk, 30 min, 14:05` |
| `Undo the last record` | `Removed: Walk, 30 min, 14:05` |
| `Save that as a quick add called porridge` | `Saved: porridge, 40 g carbohydrate` |

Siri says the line in the second column, which is read back from what was stored. The record is there as soon as you hear it, and Medata does not open. `Nothing was recorded.` means just that.

What Medata did not understand it asks for: `Add 4 units` is answered with `Bolus or basal?`, and nothing is stored until you say. A dose is in whole units, so a fraction should be answered with `How many units?`.

How well Siri understands these has not been tried on a phone; [VOICE_CHECKS.md](VOICE_CHECKS.md) says how to try it. Medata sees only the values Siri hands it, so check the units, the kind and the grams in the line, above all for a fraction such as `four and a half units`, which Siri could round.

**Foods.** This build has no food lookup, so `Record a muffin` is answered with `No source has muffin.` and `How many grams of carbohydrate?`. Say the figure and it is recorded under the food's name. The name of a quick add is asked about in the same way.

**The card.** Siri shows the record on a card: its symbol and its line, with the food's name above where the line does not have it. Two buttons sit side by side below, and a third across the card's width under them:

- `Undo` removes the record, and the card then says `Removed`.
- `Adjust` opens Medata on the record's editor.
- `Save as quick-add`, on a meal or carbohydrate record, saves it under its name in one tap, after which the button goes. A record with no name is asked for one, and keeps the button.

`Undo the last record`, said again, removes the one before, as far back as twenty.

Siri also opens pages: `open the camera`, `open log dose` and `start listening`.

## Speak from anywhere

**Speak** opens the entry sheet already listening; the rest is as in [Dictate a record](#dictate-a-record). It is on the app icon's long-press menu, and can be put in three more places:

- **The Action button:** Settings > Action Button > Shortcut, then Medata's `Speak`.
- **Control Centre:** hold an empty part of it, `Add a Control`, then Medata's `Speak`.
- **The Lock Screen:** hold it, `Customise`, and put `Speak` in place of one of the two buttons.

If the carbohydrate form is already open, Speak starts listening there. If another form is open with something typed in it, Speak waits until you close it.

## Dictate a record

The entry sheet, the page where a record is typed, has a microphone at its top right. Say what to record and the sheet fills itself in; nothing is stored until you tap its save button. The phone turns the speech into text itself and keeps no audio.

1. Open any entry: carbohydrate, insulin, glucose or activity. It does not matter which.
2. Tap the microphone. At the first use the phone asks for the microphone and for speech recognition, and may fetch its English speech language.
3. Speak. Your words show at the top of the sheet. Listening ends two seconds after the last of them, or when you tap the square that has replaced the microphone.
4. The sheet moves to the right form with the values in place. Change any of them as usual, then save.

| Say | The sheet shows |
| --- | --- |
| `4 units bolus` | Insulin, 4 units, Bolus |
| `glucose 6.4` | Glucose, 6.4 mmol/L |
| `a 30 minute walk` | Activity, Walk, 30 minutes |
| `40 grams of carbs` | Carbohydrate, 40 g |
| `4 units bolus twenty minutes ago` | The same dose, with its time set |
| `4 units bolus and glucose 6.4` | Both records in one list, with `Save 2 records` |

To say it again, tap the microphone again: the new sentence takes the place of the old. To go on without it, choose a mode from the title at the top.

## What is left empty

Medata does not guess. What it did not understand is left for you, and the save button waits for it:

- **A dose with no kind** has neither Bolus nor Basal chosen, unless [the switch](#a-dose-with-no-kind) is on.
- **A dose with unclear units**, such as `4 or 5 units`, has no units.
- **A time it did not understand**, such as `yesterday`, is shown in the time row, which stays at the present.
- **Words that are no record** are a grey row of the list and are not saved.

## Foods

This build has no food lookup, so a food you name shows as `No figure found` and you type its carbohydrate. That includes the name of a quick add. The food's name and your words are kept with the record.

Where a food's figures are known, the form shows its name, where the figures come from, and a wheel with its weight in steps of 5 g. `usual serving` beside the source means that you said no amount. Turning the wheel changes the carbohydrate, protein and fat with it; a figure you have typed over stays as you typed it. Several foods that fit are listed under `Which one?` with none chosen.

## Keep a food as a quick add

Any meal or carbohydrate entry in **Records** can become a quick add, however it was recorded and however old it is. Swipe its row to the right, tap `Save as quick-add`, and tap `Save`.

The name is filled in where the record has one: the food you dictated, or the first two foods of a photographed meal. Otherwise you type it; `Save` waits for a name of 1 to 40 characters. The quick add takes an entry's carbohydrate, protein, fat and alcohol, or a meal's carbohydrate alone, and is then in the list the carbohydrate entry opens on. Changing or deleting the record later leaves it as it is.

A meal with no carbohydrate total has nothing to save, so its row has no such action.

## A dose with no kind

**Settings > Voice** has the switch `Bolus when no kind is said`, off until you turn it on. While it is on, `4 units` is taken as 4 units of bolus. A kind you say is always the one used: `4 units basal` is basal with the switch on or off.

## Shortcuts for Siri

A shortcut of your own records from anywhere on the phone, without Medata's name. **Settings > Voice** has the steps for three: `Quick dose`, `Quick food` and `Quick reading`. For each:

1. In the Shortcuts app, tap **+**.
2. Search for the action in the table, and add it.
3. Set its value to `Ask Each Time`.
4. Rename the shortcut to a name of your own, such as `quick dose`.
5. Say that name to Siri. It asks for the value, and you answer: `4`.

| Row | Action | Set to `Ask Each Time` |
| --- | --- | --- |
| `Quick dose` | `Add insulin dose` | `Units` |
| `Quick food` | `Record food` | `Food` |
| `Quick reading` | `Record glucose` | `Value` |

Each asks for its value alone. A food also needs its carbohydrate said, as with Siri. A dose is also asked `Bolus or basal?`, unless you set `Kind` in the shortcut or turn the switch above on.

## When there is no dictation

The microphone is struck through where access was refused or the phone has no English speech language. Tap it to see why; `Open Settings` is offered where access was refused. Typing works as always.
