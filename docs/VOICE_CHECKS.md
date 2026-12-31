# Voice: what to check on the phone

Nothing of Siri runs in the simulator, so these are checked by hand, from a `phone-test-<n>` tag ([RELEASE.md](RELEASE.md#promote-code)). They are in the order of the [voice design](../specs/voice/design.md#risks-and-assumptions): first one check for each risk and assumption, then the design's phone checks. The first four decide whether the tools can be relied on at all, so make them before the rest. How voice is used is in [VOICE.md](VOICE.md).

## Before starting

- The phone has iOS 27.3 with Apple Intelligence, and the build is put on it with `make dev DEVICE=<name>`.
- Check first that the install keeps the records: [Will it erase the records](RELEASE.md#will-it-erase-the-records). Voice changes no table, so it should say nothing differs.
- **Settings > Voice**: `Bolus when no kind is said` is off unless a check says otherwise.
- **Settings > Developer**: developer mode on, so each request is kept and `medata notes report` can be read afterwards against what was said.
- Unless a check says otherwise, Medata is on screen, on Home, and the request is said with no app name.
- After each check that records, look at **Records**: the row there is what counts, not what Siri said.
- This build has no food lookup. `record a muffin` is therefore answered as a food no source has. The checks that need a looked-up food (a choice between two foods, a weight, a usual serving, a quick add's name) are marked *after the lookup*.

## The risks and assumptions

Each ends with what a failure means and the fallback the design names for it.

### 1. Siri fills in a value nobody said

This is the check that matters most: a kind, units or a time that nobody chose would be recorded as a dose.

1. Say `add 4 units`. Do it three times, undoing between.
   - Expect each time: Siri asks `Bolus or basal?` and **Records has no new dose** until you answer. Answer `bolus`: `4 units bolus, <now>`.
2. Say `four and a half units bolus`, three times.
   - Expect: Siri asks `How many units?` and records nothing. It must not record 4 or 5.
3. Say `add 4 units bolus`, three times.
   - Expect: `4 units bolus, <now>`, with the time of the request and not another.
4. Say `12 units basal`.
   - Expect: `12 units basal, <now>`. A basal dose recorded as a bolus is a failure of this check.
5. Say `record a muffin`.
   - Expect: `No source has muffin.` In the kept request (`medata notes report`), `food` is `a muffin` or `muffin`, with no weight added (`muffin 113 g` is a failure).

If it fails: a dose was recorded with a kind or units that were not said, or a food was given a weight. The fallback is to reword the value's description in `Requests.json` and the tool and run the script again; if the kind is still filled in, `kind` leaves `AddInsulinDoseIntent`, which then always asks or applies the switch, and `add 4 units basal` is served by a second tool, `AddBasalDoseIntent`. Until that is done, do not record doses by Siri.

### 2. The card and its buttons

1. Say `add 4 units bolus`. Expect a card under what Siri says: the line `4 units bolus, <time>` over `Undo` and `Adjust`.
2. Tap `Undo`. Expect the card to read `Removed`, with no buttons, and the dose gone from Records.
3. Say `add 4 units bolus` again and tap `Adjust`. Expect Medata to open on **Records** with that dose's editor up. Change it to 5 and save; Records shows 5 U.
4. Say `add 40 grams of carbs`. Expect the card to have a third button, `Save as quick-add`. Tap it. Expect `What should it be called?`; answer `porridge`. Expect `Saved: porridge, 40 g carbohydrate`, and `porridge` in the carbohydrate form's list of quick adds.

If it fails: where no card shows, or its buttons do nothing, the fallback is a plain card with no buttons; `Undo` becomes the system's own undo of the action (`UndoableIntent`), and `Adjust` and `Save as quick-add` are said instead (`undo that`, `save that as a quick add`). Voice 5.1 and 9.1 are then met only in part, and the requirements have to say so.

### 3. A question asked from inside a tool

1. With the switch off, say `add 4 units`. Expect `Bolus or basal?` to be put to you by Siri, and your answer to complete the record.
2. Say `add 4 units bolus tomorrow`. Expect `When was it?`, and nothing recorded until a time not later than now is given.
3. *After the lookup:* say a food with two matches. Expect `Which one?` with one option for each.

If it fails: where Siri says nothing, or records without asking, the fallback is that the tool returns its question as what it says and records nothing, and the answer is a whole new request (`add 4 units bolus`).

### 4. Optional, text and decimal values

1. Say `glucose 6.4`. Expect `6.4 mmol/L, <now>`, and the reading in Records as 6.4, not 6 or 64.
2. Say `record a swim`. Expect `Swim, <now>`, with no minutes.
3. Say `30 minutes of cycling an hour ago`. Expect `Cycle, 30 min, <an hour ago>`.
4. Say `add 40 grams of carbs`. Expect `40 g carbohydrate, <now>`.

If it fails: where a tool will not run or a value arrives wrong, the fallbacks are, by value: an optional kind becomes a kind with a third case, `not said`; an optional text value becomes an empty default; the glucose value becomes text read by the parser's number rule.

### 5. A food no source has hands over to the carbohydrate tool

1. Say `record a zzzz`.
   - Expect: `No source has zzzz.`, then `How many grams of carbohydrate?`. Answer `20`. Expect `20 g carbohydrate, <now>`, and in Records an intake of 20 g named `zzzz`.
2. Say `record a zzzz` again and do not answer. Expect nothing in Records.

If it fails: where the question never comes, the fallback is that `RecordFoodIntent` gains an optional `carbohydrate` value, described as never to be filled from the food and asked for by the tool itself. Every food example of the script then also expects that value empty, and check 1 is made again.

### 6. The script runs from Xcode on the phone

1. On the phone, enable UI automation in **Settings > Developer**.
2. On the Mac: `make test-siri DEVICE=<name>`.
   - Expect: `Medata Trial` is installed and comes to the front, each one-record example of `Requests.json` is said to Siri, three times over, and the run ends with no line beginning `SIRI SCRIPT FAILED:`.

If it fails: where the run stops before any request is said (as with `Timed out while enabling automation mode`), the fallback is to say the script by hand: the `say` of each example, in the file's order, three times, with developer mode on, then read the `Spoken requests` section of `medata notes report` against the file in that order. A request that never reached Medata shows as a gap. A line `SIRI SCRIPT FAILED:` is not a failure of this check: it is the script doing its work, and names the request to put right.

### 7. The shortcuts ask for a text and a decimal value

Make the three shortcuts as **Settings > Voice** shows: `Quick dose` (`Add insulin dose`, Units), `Quick food` (`Record food`, Food), `Quick reading` (`Record glucose`, Value), each with its value set to `Ask Each Time`.

1. Say `quick dose`. Expect `How many units?`; answer `4`. With the switch off, expect `Bolus or basal?` next.
2. Say `quick food`. Expect `What did you have?`; answer `a muffin`. Expect `No source has muffin.` and then the grams asked for.
3. Say `quick reading`. Expect `What was the reading?`; answer `6.4`. Expect `6.4 mmol/L, <now>`.

If it fails: where `Record food` or `Record glucose` is not among Medata's actions, or `Ask Each Time` is not offered for its value, the fallback is to leave the value unset in the shortcut; the tool then asks for it with its own question.

### 8. The trial copy beside Medata

What the trial copy is, and how to put a build in it by hand, is in [TRIAL_COPY.md](TRIAL_COPY.md).

1. With both `Medata` and `Medata Trial` installed, bring `Medata Trial` to the front and say `add 4 units bolus`.
   - Expect: the dose is in `Medata Trial`'s Records and **not** in Medata's.
2. After a run of `make test-siri`, read Medata's own Records. Expect none of the script's records there.

If it fails: where a request went to the wrong one of the two, the fallback is that the script names the trial copy in every request (`add 4 units bolus in Medata Trial`), and the wording without a name is checked by hand, as in check 1.

### 9. A shortcut with the app not running

1. Close Medata from the app switcher. From the Lock Screen, say `quick dose` and answer `4`, then `bolus`.
   - Expect: `4 units bolus, <now>`, with Medata not opening, and the dose in Records when you open it.
2. Restart the phone and, before unlocking it, say `quick dose`. Expect `Nothing was recorded.` after the units, and nothing in Records.

If it fails: where the shortcut says nothing or ends with an error, the tool ran before the app had registered what it writes through. The fallback is that the tool opens the app's data itself, as a launch does.

### 10. The launchers are offered once

1. Say `open the camera in Medata`. Expect the camera to open, once, with no question about which action.
2. In the Shortcuts app, search the actions for Medata. Expect `Capture`, `Log dose` and `Speak` once each.
3. Add the `Speak` control to Control Centre. Expect it to be offered, and to open the entry sheet listening.

If it fails: where a launcher is listed twice or the controls are gone, the fallback is that the three launcher tools move to the app target and the controls keep plain intents.

### 11. The Action button

1. **Settings > Action Button > Shortcut**: choose Medata's `Speak`.
2. Press the button from the Lock Screen and from another app. Expect the entry sheet, already listening.

If it fails: where `Speak` is not offered there, the fallback is a shortcut of your own holding the one action `Speak`, with the button set to that shortcut, and a fourth set of steps in Voice settings.

### 12. Two seconds of silence

1. Open the entry sheet, tap the microphone and say slowly, with a breath between the two halves: `a muffin … and four units bolus`.
   - Expect: a list of two records, `Save 2 records`.
2. Say `twelve units basal … twenty minutes ago` as slowly.
   - Expect: the insulin form with 12, basal, and the time twenty minutes back.

If it fails: where listening ends at the breath and only the first half is understood, the fallback is a longer pause (`SpokenEntryModel.pause`), or listening that ends only at a tap.

### 13. Siri's custom actions are as the preview has them

There is nothing to do until iOS is updated. After any update of iOS, make checks 1 and 6 again before recording by Siri. Dictation on the entry sheet and your own shortcuts do not depend on the preview.

### 14. Siri hears `Medata`

1. From the Home Screen, say `open the camera in Medata`, ten times.
   - Expect: the camera, ten times. Note what Siri heard each time it did not (`data`, for one).
2. Say `log a dose in Medata`. Expect the insulin form.

If it fails: the fallback is to give the spellings Siri heard to `INAlternativeAppNames` in the app's Info.plist.

## The design's phone checks

### 15. Every tool, with Medata on screen and no name (10.1)

Say each, and read Records after each:

| Say | Expect |
| --- | --- |
| `add 4 units bolus` | `4 units bolus, <now>` |
| `12 units basal twenty minutes ago` | `12 units basal, <twenty minutes ago>` |
| `record a muffin`, then `48` | `No source has muffin.`, the grams asked for, `48 g carbohydrate, <now>` |
| `add 40 grams of carbs` | `40 g carbohydrate, <now>` |
| `glucose 6.4` | `6.4 mmol/L, <now>` |
| `30 minutes of cycling` | `Cycle, 30 min, <now>` |
| `undo the last record` | `Removed: Cycle, 30 min, <time>` |
| `save that as a quick add` | See check 20 |
| `capture`, `log dose`, `speak` | The camera, the insulin form, the entry sheet listening |

### 16. The three shortcuts, from the Lock Screen and from another app (10.2)

Run `quick dose`, `quick food` and `quick reading` from the Lock Screen, and again with another app on screen. Expect each to ask only for its value (and a dose its kind, with the switch off), to record without opening Medata, and to say the record's line.

### 17. A dose by shortcut, with the switch on and off (1.5)

1. Switch off: `quick dose`, `4`. Expect `Bolus or basal?`.
2. Turn `Bolus when no kind is said` on: `quick dose`, `4`. Expect `4 units bolus, <now>` with no second question.
3. Switch still on, with Medata on screen: `add 12 units basal`. Expect `12 units basal`: a kind that is said is the one recorded.
4. Switch still on: dictate `4 units` on the entry sheet. Expect `Bolus` selected. Turn the switch off again.

### 18. The card's three buttons (5.1, 9.1)

Check 2.

### 19. `undo the last record` (5.2)

1. Say `add 4 units bolus`, then `glucose 6.4`, then `undo the last record` twice.
   - Expect: `Removed: 6.4 mmol/L, <time>`, then `Removed: 4 units bolus, <time>`, and neither in Records.
2. Dictate a dose on the entry sheet and save it, then say `undo the last record`. Expect the dictated dose removed.
3. Say it once more than there are records. Expect `Nothing to undo.`

### 20. `save that as a quick add` (9.2)

1. Say `record a muffin`, answer `48`, then `save that as a quick add`.
   - Expect: `Saved: muffin, 48 g carbohydrate`, and the quick add in the carbohydrate form's list.
2. Say `add 40 grams of carbs`, then `save that as a quick add`. Expect `What should it be called?`; the name you answer is the quick add's.

### 21. `record a pint` (9.3)

*After the lookup.* Expect `A pint: 17 g carbohydrate, quick add`, and in Records an intake of 17 g marked as a quick add. `two pints` gives 34 g. In this build both are answered with `No source has pint.`

### 22. Capture and Log dose by Siri, with the app's name (8.1)

From the Home Screen: `open the camera in Medata`, and `log a dose in Medata`. Expect the camera and the insulin form, as before voice.

### 23. Speak from the Action button, Control Centre and the Lock Screen (10.3)

Check 11 for the button. Add the `Speak` control to Control Centre and to the Lock Screen, and use each. Hold Medata's icon and choose `Speak`. Expect the entry sheet, listening, each time, also where Medata was not running.

### 24. A dictated sentence in aeroplane mode (6.1)

Turn aeroplane mode on. Open the entry sheet, tap the microphone and say `four units bolus`. Expect the insulin form with 4 and bolus, as with a network. The first use of dictation fetches the speech language and needs a network once; make this check after one dictation has worked.

### 25. The records of the build before are all there (8.2)

Before installing, note the count and the newest row of Records. After installing, expect the same. If Records is empty, the tables differed: [put a copy back](RELEASE.md#put-a-copy-back).

## Afterwards

Write the tag and the date in [Closing a spec](../specs/README.md#closing-a-spec). Each check that failed becomes a task in `specs/voice/tasks.md`, with the design's fallback as its work.
