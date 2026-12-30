# Checking estimates on a phone and against a scale

How to find out whether Medata finishes an estimate on a real phone, and whether the estimate is right, with what the checks have shown so far. No Swift or machine learning is needed. The Mac must be set up as in [QUICKSTART.md](QUICKSTART.md).

An *estimate* is the app's carbohydrate figure for a photographed meal. It comes from *models*, programs trained on examples: one names the foods in the photo, others work out their shape. A *capture* is one photographed meal with everything the app measured. Its *bundle* is the file that holds it.

## What is checked, and how

| Question | Check | What answers it |
| --- | --- | --- |
| Does the app finish an estimate on the phone? | `make test-phone CAPTURE=<bundle>` | A second copy of the app, Medata Trial, repeats a stored capture. The command prints each result, its time and the least memory left, and a line starting `FAIL` for anything missing ([more](QUICKSTART.md#run-the-tests)) |
| Does one model fit the phone? | `medata phone-run` | The model runs alone in a small app of its own. The command prints its time and memory, and where it stopped if it did not finish ([more](MODEL_TRAINING.md#try-a-model-on-the-phone)) |
| Does the Mac give the same answer? | `medata replay <attempt>` | The Mac repeats the calculation from what the models gave on the phone. `difference` is 0.01 g or less when they agree |
| Is the answer right? | A weighed plate, below | The scale |

`medata` is short for `swift run --package-path Tools/medata medata`, run from the repository's folder. An *attempt* is the identifier of one capture.

## Weigh a plate

### On the phone

1. In **Settings > Developer**, turn on **Developer mode**. **Capture bundles** appears below it, already on; leave it on.
2. Weigh each food without its plate, in the state it will be photographed. Raw or cooked potatoes both do.
3. Put the food on the plate, tap **Capture**, and take the photo. The *review*, the page with the estimate, opens.
4. Open the menu at the top (**…**) and choose **Weighed mass**. Type the grams beside each food. If the app named a food wrongly, swipe its row left, tap **Remove**, and use **Add a food** for the right one. Tap **Save weighed mass**.
5. Tap **Record**, the button that also shows the carbohydrate. The weight is stored only then.

If the meal is already recorded, open it from **Records**: the same menu has **Weighed mass**, and there saving stores it at once.

**A weight typed in a note is not counted.** The accuracy reports use only `Weighed mass` on a recorded meal, and score it only when every food listed has a weight ([training 1.1](../specs/training/requirements.md#1.1), [8.5](../specs/training/requirements.md#8.5)). Correcting a food or its grams on the review is not a weight either.

### On the Mac

Plug the phone in and unlock it. The *corpus* is the folder on the Mac that collects captures.

```sh
export DEVICE="<name>"                            # as xcrun devicectl list devices shows it
export MEDATA_CORPUS="$HOME/repos/medata-corpus"
medata() { swift run --package-path Tools/medata medata "$@"; }

medata corpus init         # the first time only
medata pull --bundles      # copy from the phone

# the newest captures, with their identifiers
sqlite3 $MEDATA_CORPUS/index.sqlite 'SELECT attempt, time, result, weighed FROM captures ORDER BY time DESC LIMIT 5'

medata replay <attempt>    # the same calculation, on the Mac
medata benchmark           # every weighed capture against the scale
```

If `corpus init` says `not empty`, that folder holds something else: set `MEDATA_CORPUS` to a new one, outside the repository.

`make test-phone` takes a bundle from the same folder: `$MEDATA_CORPUS/captures/<attempt>.medatabundle`.

`benchmark` gives error figures from two scored meals up. About half of the weighed meals, picked by their identifier, are kept to adjust the app's volumes and are listed as `fit side`, not scored. **Settings > Benchmark** shows the same figures on the phone.

## Read the result

Each food is worked out in two steps:

```text
grams        = volume (cm³) × density (grams in one cm³)
carbohydrate = grams × carbohydrate per 100 g ÷ 100
```

The review shows the names and grams. The volumes are in **Settings > Estimation log**: open the entry, then look under **Foods** and **Methods**, at the method named in **Chosen method**. `medata replay` prints them too. Density and carbohydrate per 100 g come from the app's food database.

**Example: two whole potatoes, 355 g on the scale.** The app split them into two foods:

| Food named | Volume | Density | Grams | Carbohydrate per 100 g | Carbohydrate |
| --- | --- | --- | --- | --- | --- |
| `Boiled potato` | 185 cm³ | 0.59 | 109 g | 17.5 g | 19 g |
| `Biscuits` | 147 cm³ | 0.633 | 93 g | 65.6 g | 61 g |
| **The app** | **332 cm³** | | **202 g** | | **80 g** |
| Both parts as potato | 332 cm³ | 0.59 | 196 g | 17.5 g | 34 g |
| **The scale** | | | **355 g** | 17.5 g | **62 g** |

Take the possible faults in this order:

1. **Wrong food: read the names.** `Boiled potato` was right; `Biscuits` was wrong, and holds nearly four times the carbohydrate for its weight.
2. **Wrong weight: put the right name on every part and compare the grams.** 196 g against 355 g is 45 % too light. The wrong food hid this: 80 g looks closer to 62 g than 34 g does.
3. **Volume or density: compare the volume with one measured another way,** such as the water the food displaces. The app measures from above, so it counts the gap under a round food's sides too: its volume should be somewhat more than the water's.

Here both are suspects. A solid potato is about 1.08 g/cm³ (approximate, not from a source checked here), so 355 g of potato is about 330 cm³ of water displaced. The app's 332 cm³ is no more than that, though it should be: the volume may be too small. The density of 0.59 is too low either way, since it would need about 600 cm³ to make 355 g. One plate cannot say how much each is out, because a wrong volume and a wrong density can give the same grams. Several plates of different foods and shapes tell them apart.

## What is known so far

| Checked | Result | How sure |
| --- | --- | --- |
| Estimates finish on the phone, camera on | 4 of 4, in 16 to 22 s, with at least 1.1 GB of memory left | Good for one plate in 1-view: one estimate in Medata and three in a row in the trial copy, all of the same photo |
| The same, camera off | 18 of 18, in 8 to 16 s, with at least 2.0 GB left | Good for stored captures |
| The Mac gives the phone's total | 15 of 15 | Good for the calculation. 14 of them used another reconstruction model, and a replay does not run the models again |
| The *reconstruction model*, which works out a food's shape from the photo: Depth Pro 2 L, in the app, against Depth Pro | Volume typically 17.4 % out against 30.7 % (medians), on 140 dishes | Good that it is the better on these dishes. Their true volume is from a depth sensor overhead, not a scale, and each model was given the true size |
| The same two models on the phone's own photos | 31 % out against 19 %, on 4 captures | Not settled: too few |
| Carbohydrate against a scale | 80 g for 62 g, on 1 plate, the example above | One plate, its weight in a note, so in no accuracy report |

**A fix for dishes is not in the app.** On a dish with a raised rim, the app can place the surface under the food too high and so measure too little. The fix lowers that surface.

- On 585 dishes it cut the typical volume error from 13.1 % to 8.7 %, but 418 of them were one plate shape. With each shape counted equally there was no clear gain.
- On the 47 where the area the app reads round the food runs past the dish's edge, the error rose from 12 % to 39 %.
- On the potatoes it changes 332 cm³ to 346 cm³, too little to explain the missing weight.

Weighed meals on everyday plates and bowls decide whether it goes in. The code is at the tag `pending-resting-surface`. `git show pending-resting-surface` explains it and gives the steps to try it.
