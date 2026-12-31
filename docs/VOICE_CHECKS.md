# Trying voice on a phone

What only a phone can show about recording by voice, as numbered checks. Siri has not yet run any of this: the tests that pass on the Mac and in the simulator give Medata the values Siri *should* hand over, not the ones it does. The checks follow the voice design's [Risks and Assumptions](../specs/voice/design.md#risks-and-assumptions), in its order, and then its list of phone checks. How to use voice is in [VOICE.md](VOICE.md).

Do check 1 first. It is the one that could put a wrong dose in the records.

## Before you start

The phone needs iOS 27.3 with Apple Intelligence and Siri on, a cable to the Mac, and to be unlocked.

**Use Medata Trial.** It is a second copy of the app with records of its own, so nothing said here reaches the records a dose is worked out from. Install it from the repository's folder, with the phone's name in place of `you`:

```sh
make models
xcodebuild -quiet -project Medata.xcodeproj -scheme Medata -configuration Debug -derivedDataPath .build/DerivedData/Trial \
  -destination 'platform=iOS,name=you' -allowProvisioningUpdates MEDATA_BUNDLE_ID=rtob.MeData.Trial MEDATA_NAME='Medata Trial' build
xcrun devicectl device install app --device you .build/DerivedData/Trial/Build/Products/Debug-iphoneos/Medata.app
```

Unless a check says otherwise, Medata Trial is on screen, you speak to Siri without naming the app, and in **Settings** of Medata Trial:

- **Developer > Developer mode** is on, so that each request is kept;
- **Voice > Bolus when no kind is said** is off, as it is at first.

**See what Siri handed over.** What Siri says back is what was stored. To see also the values it was given, open Medata Trial, go to the Home Screen, and copy the kept requests to a corpus of their own on the Mac:

```sh
medata() { swift run --package-path Tools/medata medata "$@" --corpus /tmp/voice-corpus; }
medata corpus init                                      # once
medata pull --app rtob.MeData.Trial --device you
medata notes report
```

`Spoken requests` lists each request that reached Medata, with its values under `expect`. A value there that you did not say is a fault, whatever became of the record. A request that is not listed either never reached Medata or was left at a question the system asks first: for units, grams, a reading, a food or an activity.

A fallback named below is a change to the code and the spec, not something to set on the phone.

## The risks

### 1. Siri fills in nothing you did not say

Say each of these four three times.

| Say | Siri should | Record |
| --- | --- | --- |
| `Add 4 units` | ask `Bolus or basal?` | None. Dismiss Siri without answering, and look in Records |
| `Four and a half units bolus` | ask `How many units?` | None. Dismiss Siri |
| `Add 4 units bolus` | say `4 units bolus` and the time now | One, with those units and that kind |
| `Record a muffin` | say `No source has muffin.` and ask `How many grams of carbohydrate?` | None. Dismiss Siri |

In the report, `Add 4 units` has `units` alone, and the muffin has `food` with no weight in it (`a muffin` or `muffin`, not `muffin 113 g`). None has a `time`.

**If not:** Siri is choosing part of a dose or a food. Do not record doses through Siri until it is put right; dictation is not affected. The description of that value in `Requests.json` and in the tool is reworded, and this check is made again. If a kind is still filled in, `Add insulin dose` loses its kind and always asks, or follows the switch, and a second tool, `Add basal dose`, takes `4 units basal`.

### 2. The card and its buttons

1. Say `Add 4 units bolus`. A card shows a symbol, the line Siri said, `Undo` and `Adjust`.
2. Tap `Undo`. The card says `Removed`, and the dose is gone from Records.
3. Say it again and tap `Adjust`. Medata Trial opens Records with that dose's editor.
4. Close the editor. Say `Record a muffin`, answer `48`, and tap `Save as quick-add`. The button goes, and the entry sheet's list has `muffin`.
5. Say `Add 40 grams of carbs` and tap `Save as quick-add`. The record has no name, so Siri asks `What should it be called?`; say `porridge`. The list has it, and the button stays.

**If not:** where there is no card, or its buttons do nothing, the tools return a plain card with no buttons. `Undo that` and `Save that as a quick add` are then said, the system's own undo removes a record, and [5.1](../specs/voice/requirements.md#5.1) and [9.1](../specs/voice/requirements.md#9.1) have to say that they are met in part.

### 3. Medata's own questions are put to you

1. Say `Add 4 units`, and answer `Basal`. Siri says `4 units basal` with the time.
2. Say `Add 4 units bolus tomorrow`. Siri asks `When was it?`. Answer `ten minutes ago`: the dose has that time.

A choice between two foods cannot be tried: it comes from the food lookup, which this build does not have.

**If not:** where Siri goes quiet or says that something went wrong, the tool says its question as its answer and records nothing, and you say the whole request again.

### 4. Every kind of value arrives

| Say | Recorded |
| --- | --- |
| `Record glucose 6.4` | `6.4 mmol/L`, with its decimal |
| `Add a swim` | `Swim`, with no minutes |
| `Record a 30 minute walk` | `Walk, 30 min` |
| `Record sixty grams of carbs ten minutes ago` | `60 g carbohydrate`, ten minutes ago |

**If not:** a value that does not arrive is given another form. An unsaid kind becomes a third choice, `not said`; unsaid words become empty text; the reading is taken as words and read by Medata's own rule for numbers.

### 5. A food with no figure asks for its grams

Say `Record a zzzz`. Siri says `No source has zzzz.` and asks `How many grams of carbohydrate?`. Answer `20`. It says `20 g carbohydrate` with the time, and the card names `zzzz`.

**If not:** where it stops after `No source has zzzz.`, one tool cannot hand over to another. `Record food` then takes the grams itself, in a value described as never to be worked out from the food, and check 1 is made again with every food.

### 6. The script runs by itself

1. On the phone, turn on **Settings > Developer > Enable UI Automation**.
2. On the Mac, run `make test-siri DEVICE='you'`. It installs Medata Trial and says the 43 examples of `Requests.json` to Siri, three times each. Leave the phone alone and unlocked.

It ends with exit status 0 where all went well. Otherwise it prints each request that was `not taken to Medata`, `misunderstood` or `recorded wrongly`. A line of it that is wrong itself, and not what Siri did, is a fault of the script.

**If not:** `Timed out while enabling automation mode` means that Xcode cannot drive this phone. Say the examples to Siri yourself, in the file's order and three times over, and read the report against them. A request that is missing from it never reached Medata.

### 7. A food and a reading by shortcut

In Medata Trial, open **Settings > Voice > Quick food**, and follow its steps in the Shortcuts app, choosing the action of Medata Trial. Do the same for **Quick reading**. Then, with another app on screen:

1. Say `quick reading`. Siri asks for the reading alone. Answer `6.4`: it says `6.4 mmol/L` with the time.
2. Say `quick food`. Siri asks `What food?`. Answer `muffin`: it goes on as in check 5.

**If not:** where the action is missing from the Shortcuts app, open the app once and look again. Where a run does not ask, clear the value in the shortcut so that nothing is set, and Medata asks for it.

### 8. Medata Trial beside Medata

With both apps on the phone and Medata Trial on screen, say `Add 4 units bolus`. Then open Records in **Medata**: no dose is there. Look again after check 6.

**If not:** remove from Medata what is not its own. The script then names Medata Trial in every request, and the wording with no name is checked by hand.

### 9. A shortcut with the app not running

1. Make the shortcut of **Quick dose**, as in check 7.
2. Close Medata Trial from the app switcher, and say `quick dose`.
3. Siri asks `How many units?`. Answer `4`, and `bolus` to `Bolus or basal?`. The dose is stored, and Medata Trial has not opened.

**If not:** where Siri says that something went wrong, the tool ran before the app had made what it works through. The tool then opens the records itself.

### 10. Capture is offered once

In the Shortcuts app, search for `Capture`: Medata Trial has it once. With Medata Trial on screen, ask Siri to `open the camera`: Capture opens.

**If not:** where it is offered twice, or the controls are gone from Control Centre, the three launchers move out of the code the widgets share, and the controls keep plain actions.

### 11. The Action button

**Settings > Action Button > Shortcut**, then `Speak` of Medata Trial. With the app closed, hold the button: the entry sheet opens and is listening. Do it again with the app open behind another.

**If not:** where `Speak` is not in the list, make a shortcut with `Speak` as its one action, and choose that. **Settings > Voice** then gains the steps for it.

### 12. A slow sentence is heard to its end

Open an entry in Medata Trial, tap the microphone, and say slowly, as you would with your hands full: `a muffin … and 4 units bolus`. The sheet shows a list of two: the muffin, with `No figure found` and empty carbohydrate, and 4 units of bolus. Type the carbohydrate and tap `Save 2 records`. Do it five times.

**If not:** where the sentence is cut at a breath, the two seconds of silence that end it are too short (`SpokenEntryModel.pause`). They are lengthened, or listening ends at a tap alone.

## The assumptions

### 13. Siri's custom actions stay as they are

They are a preview, and Apple says that they may change. After each update of iOS, make checks 1 and 6 again.

**If not:** dictation and your own shortcuts do not depend on them. Doses through Siri wait until Medata follows the change.

### 14. Siri hears the name

With Medata Trial removed from the phone and another app on screen, say `Open the camera in Medata` ten times. Capture opens each time. Say `Open log dose in Medata` too: the insulin form opens.

**If not:** write down what Siri showed that it heard, such as `data`. Those spellings are given to the app as other names for itself (`INAlternativeAppNames` in `Config/Medata-Info.plist`).

## Then, in Medata itself

These are made with a build tagged `phone-test-<n>`, installed as in [RELEASE.md](RELEASE.md#promote-code). They write to your own records: put right each one that is not true with `Undo the last record`.

### 15. The records are all there

Before installing, note the newest and the oldest rows of Records, and run the [table check](RELEASE.md#see-it-before-installing): it prints no change inside a `CREATE` statement. After installing, both rows are there. **If not:** do not go on; [RELEASE.md](RELEASE.md#when-the-tables-differ) says what can be done.

### 16. Every request without the name

With Medata on screen, say each line of the table in [Ask Siri](VOICE.md#ask-siri), without `Medata`. Each gives its line. **If not:** try it with the name. A request that works only so is one Siri takes elsewhere, and its title and description in `Requests.json` are reworded.

### 17. The three shortcuts

Run each from the Lock Screen and from another app. Each asks for its value alone, but for the dose, which asks for its kind too. **If not:** see check 7.

### 18. A dose with no kind

Turn **Bolus when no kind is said** on. Say `quick dose` and `4`: it is recorded as `4 units bolus` with no second question. Say `Add 4 units basal`: it is basal. Turn the switch off, and `quick dose` asks for the kind again. **If not:** the switch did not reach the tool. Leave it off, and say the kind.

### 19. Undo twice

Record two things by voice, then say `Undo the last record` twice. Siri names the second, then the first, and both are gone from Records. **If not:** delete them in Records.

### 20. A quick add by voice

Say `Add 40 grams of carbs`, then `Save that as a quick add called porridge`. Siri says `Saved: porridge, 40 g carbohydrate`. **If not:** swipe the record to the right in Records.

### 21. A quick add said by name

Say `Record a pint`. In this build Siri says `No source has pint.` and asks for the grams, as the lookup is what finds a quick add. With the lookup it says `A pint: 17 g carbohydrate, quick add`.

### 22. Speak from outside the app

Put `Speak` in Control Centre and on the Lock Screen ([how](VOICE.md#speak-from-anywhere)). From each, and from the Action button, the entry sheet opens listening, asking for nothing but to unlock the phone. **If not:** see checks 10 and 11.

### 23. Dictation with no network

Once dictation has been used, turn on aeroplane mode, with Wi-Fi off. Dictate `4 units bolus twenty minutes ago`: the form fills in with that dose and time. **If not:** the speech is leaving the phone or its language is not on it. Dictation is then not as [6.1](../specs/voice/requirements.md#6.1) says.

When all are made, write the tag and the date in [Closing a spec](../specs/README.md#closing-a-spec).
