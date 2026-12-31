# From a branch to the phone

How a change, in code or in a model, reaches the iPhone someone relies on, how to tell what is on that phone, and how to go back. Training a model and putting it in the app's folder comes before this, in [MODEL_TRAINING.md](MODEL_TRAINING.md). First-time set-up is in [QUICKSTART.md](QUICKSTART.md).

A few words first. A *simulator* is an iPhone that runs in a window on the Mac. *Signing* marks a build with the identity of an Apple developer team; a phone runs only signed builds. A *tag* is a git tag, the name a build is known by.

There is no server. A release is an app built on a Mac and copied to a phone over a cable or the local network. The app, its models and its food database travel together in one bundle; the user's records stay on the phone, in one SQLite database that the new build opens. So two questions matter before every install: which commit is this, and [will it erase the records](#will-it-erase-the-records)?

## The stages

| Stage | Command | What passing proves | What it does not |
| --- | --- | --- | --- |
| 1. Branch | `make lint`, and the tests of what you touched | The style, network and secret rules hold, and that part works | That the app still builds |
| 2. `integration` | `make lint`, `make test`, `make test-ui` on the merged code | The whole app works in a simulator, in a Debug build with *stub models*, stand-ins that give a fixed answer | Anything about the real models, the camera, Bluetooth or a locked phone |
| 3. Release build | `make release` | The optimised build compiles for a phone, is signed, and holds every model `Config/bundled.json` lists | That it runs. Nothing is installed |
| 4. Rehearsal, when the tables differ or you are unsure | [On a simulator](#rehearse-it-on-a-simulator) | Whether the records are kept | |
| 5. The phone | Tag `phone-test-<n>`, then `make dev` | The real camera, models and data, by the checks you make on it | |

A stage's gate is the command's exit status. Nothing enforces the order: no server runs these commands, and `make dev` installs whatever is checked out, tested or not.

What does not exist: there is no App Store or TestFlight distribution, no CI, no remote store for models, no second phone to try a build on, and no make target that installs a Release build.

### If you know servers and OpenTofu

- **Development, staging, production.** The simulator is development. The phone is production. Nothing is staging: the simulator has no camera, so a model's first real run is on the phone.
- **Lock file.** `Config/bundled.json` pins each model by checksum, as `uv.lock` or `package-lock.json` pins packages. `make models` is the install step, and refuses a file whose checksum is another. The likeness ends at the source: the files come from `data/` on one Mac, not from a registry.
- **Plan and apply.** `make models` applies `bundled.json` to `Medata/Resources/`: it copies what is missing or different, removes what is not listed, and changes nothing the second time. `make dev` is an apply with no plan. No state file says what is on the phone; you [read it off the phone](#what-is-on-the-phone). The [table check](#will-it-erase-the-records) is the part of a plan you do by hand, and a difference there means what "must be replaced" means: destroy, then create.
- **Rolling back** puts the old app back. As with a database that was replaced, it does not put erased data back.

## Will it erase the records

There are no migrations. When a new build first starts, it compares the tables, indexes and triggers it would create with those in the stored database. If they differ at all, in either direction, newer or older, it erases the database and starts empty. It does not ask, and says nothing. iOS may start the app in the background, for a glucose reading, so this can happen before anyone opens it. The comparison is of the SQL text, so a changed space or comment inside a `CREATE` statement counts. Debug and Release behave alike. Deleting the app from the phone removes the records whatever the tables, and the settings with them.

| Erased | Kept |
| --- | --- |
| Every meal, intake, insulin dose, glucose reading and activity, with corrections and dose workings | Settings, quick-add presets, scheduled doses |
| Each meal's photos, depth and mask | Keys and passwords, in the Keychain |
| What developer mode collected: the estimation log, weighed meals, capture bundles, notes and spoken requests | What is already on the Mac, from a [copy](#keep-a-copy-first), `medata pull` or an export |

Where Apple Health is a glucose source, its readings of the last 90 days are read in again.

### See it before installing

Compare the table definitions of the commit on the phone with those of the one to install. Run this in the checkout, with `old` from [What is on the phone](#what-is-on-the-phone):

```sh
old=phone-test-5 new=HEAD
for c in $old $new; do git grep -lE 'CREATE (TABLE|INDEX|TRIGGER)' $c -- Packages/MedataKit/Sources; done \
  | cut -d: -f2 | sort -u \
  | xargs git diff $old $new -- Packages/MedataKit/Sources/MedataKit/Schema.swift
```

- **Nothing printed:** the tables are the same, and the records are kept.
- **A change inside a `CREATE` statement, a new or removed one, or a change to the list in `Schema.swift`:** the records are erased.
- **Only other Swift code changed in those files:** the tables are the same. If in doubt, rehearse it.

### Rehearse it on a simulator

This does on a simulator what the install will do on the phone. Use a simulator with nothing on it you want to keep. Check out the commit that is on the phone, then:

```sh
SIM="iPhone 18 Pro"                 # a name from: xcrun simctl list devices available
APP=.build/DerivedData/Build/Products/Debug-iphonesimulator/Medata.app
records() { sqlite3 "$(xcrun simctl get_app_container "$SIM" rtob.MeData data)/Library/Application Support/Medata/medata.sqlite" 'select count(*) from event'; }

xcrun simctl boot "$SIM"            # an error that it is already Booted is fine
make debug-stub
xcrun simctl install "$SIM" $APP
SIMCTL_CHILD_MEDATA_SEED=timeline xcrun simctl launch "$SIM" rtob.MeData   # writes six sample records if there are none
sleep 5; records                                                           # 6
```

Check out the commit to install, and in the same shell:

```sh
make debug-stub
xcrun simctl install "$SIM" $APP
xcrun simctl launch "$SIM" rtob.MeData
sleep 5; records                                                           # 6: kept. 0: erased
```

### Keep a copy first

**To be able to come back,** copy the app's whole data folder to the Mac before the install. With the app closed on the phone:

```sh
PHONE="<name>" COPY=~/medata-copy-$(date +%Y%m%d)
xcrun devicectl device copy from --device "$PHONE" --domain-type appDataContainer \
  --domain-identifier rtob.MeData --source 'Library/Application Support/Medata' --destination "$COPY"
sqlite3 "$COPY/medata.sqlite" 'select count(*) from event'    # the number of records copied
```

It holds the database with its `-wal` file, each meal's files and what developer mode collected. It is health data in plain files: keep it outside the repository. [Put a copy back](#put-a-copy-back) says how it returns. The same copy and return were tried on a simulator, where every record came back; they have not been tried on a phone.

**To have a copy to read,** use **Settings > Export**. It hands a zip to the share sheet: `medata.sqlite`, which any SQLite tool opens, a folder of files for each meal, and a manifest. It cannot be put back: it leaves out some tables, so the app would find the tables different and erase it.

## Promote code

A build that is not yet trusted goes in the second copy, Medata Trial, and leaves Medata as it is: [TRIAL_COPY.md](TRIAL_COPY.md).

1. **Merge** the branch into `integration` and run stage 2's commands there ([AGENTS.md](../AGENTS.md#making-a-change)). `git status` must be clean, or the build's stamp ends in `-dirty` and names no commit exactly.
2. **Check the tables**, as above. If the records would go, [copy them](#keep-a-copy-first), and have the word of the person whose records they are.
3. **Build for Release:** `make release`. It installs nothing; it is here because it alone fails on a missing model.
4. **Tag** the commit with the next number:

   ```sh
   git tag -l 'phone-test-*' --sort=-v:refname | head -1   # the last one
   git tag phone-test-<n>
   ```

5. **Install.** Unlock the phone, then:

   ```sh
   xcrun devicectl list devices      # the phone's name; State is connected or available
   git checkout phone-test-<n>
   make dev DEVICE=<name>
   git checkout integration
   ```

   The app is installed, not opened. It replaces the one on the phone, since every build has the same identifier, `rtob.MeData`. From here on the records may be gone, if the tables differ.
6. **Confirm** [what is on the phone](#what-is-on-the-phone), and that Records still lists the records.
7. **Check it by use.** Each spec's `design.md` ends its Testing Strategy with what to check on a phone. Write the tag and the date in [Closing a spec](../specs/README.md#closing-a-spec). That record is how you know later which build last worked; a `phone-test` tag alone says only that a build was to be installed.

### Debug or Release on the phone

`make dev` installs a **Debug** build: the same app and models, with most code not optimised, and with test hooks that act only when the app is started from a Mac with `MEDATA_…` variables. The estimation code is optimised in both. Debug does not check for missing models: it builds without them, and `Config/print-bundled.sh` only warns.

`make release` leaves its app in `.build/DerivedData/Build/Products/Release-iphoneos/Medata.app`, about 1.4 GB, nearly all of it the reconstruction model. It is signed for development, like the Debug build, so it runs only on phones registered with the Apple team. The command that installs it is the one `make dev` uses:

```sh
xcrun devicectl device install app --device <name> .build/DerivedData/Build/Products/Release-iphoneos/Medata.app
```

Either way the signature has an end date, up to a year ahead, after which the app does not open until it is built and installed again. The records are kept. To read the date, for the Release build:

```sh
security cms -D -i .build/DerivedData/Build/Products/Release-iphoneos/Medata.app/embedded.mobileprovision | grep -A1 ExpirationDate
```

## Promote a model

A model is promoted by a commit, like code. The model itself is not in git; the commit holds its *pin*.

```text
data/runs/<run>/export/        the trained model, on the Mac, not in git
        │  Tools/bundle.py     refuses an export that failed its check
        ▼
Config/bundled.json            the pin: run, version, checksum. In git
        │  make models         run by make debug, release and dev
        ▼
Medata/Resources/*.mlpackage   the copy that is built into the app. Not in git
```

1. **Bundle it** with `Tools/bundle.py`, the last step of [MODEL_TRAINING.md](MODEL_TRAINING.md#the-seven-steps).
2. **See what the build will carry:**

   ```sh
   git diff Config/bundled.json
   SRCROOT=$PWD Config/print-bundled.sh
   ```

   The second prints a line for each entry, such as `bundled segmenter 5492381a83a0`, and a warning for a file that is not the one recorded.
3. **Run the tests.** They use stub models, so they show that the app still works, not that the model is good. The evidence for the model is its export check and its scores, and later the [weighed meals](MODEL_TRAINING.md#judging-a-model-on-real-meals). No score stops a model from being bundled: that is your decision.
4. **Commit** `Config/bundled.json` alone, or with `Medata/Resources/FoodDatabase.json` or `estimate-order.json` when it is one of those that changed. These two are in git whole.
5. **Go on as for code**, from the merge. A new model does not change the tables, so by itself it erases nothing.

Promote a model in a commit of its own. It can then be taken back alone.

### Keep the runs

A commit can be built whole only while the runs its `bundled.json` names are in the data folder. That folder is the only copy, and git does not notice when a run is deleted. A build needs each run's `export/` folder and nothing else of it. To copy those to another Mac or a disk:

```sh
jq -r '.[].run // empty | . + "/export"' Config/bundled.json | rsync -a -r --files-from=- data/ <destination>/
```

There, `MEDATA_DATA=<destination> make models` finds them. Do it after each model is bundled: nothing does it for you.

If this Mac is lost, so are the training runs and datasets in `data/`, the corpus of captures, and every commit and tag not pushed. The phone keeps its records.

## What is on the phone

**The build.** In the app, **Settings > About**, the last row, Build, is the *stamp*: `<commit>[-dirty]-<date>-<time>`, such as `4290c856-20261226-143428`. The time is when it was built, by the Mac's clock. `-dirty` means that tracked files differed from the commit. To find its tag:

```sh
git tag --points-at 4290c856
git log -1 4290c856
```

The app's version number is always 1.0 and says nothing.

**The models.** `git show 4290c856:Config/bundled.json` says what the build should carry. What it does carry is in the line the app logs when it starts. Open Console on the Mac, select the phone, turn on Action > Include Info Messages, filter by `subsystem:rtob.MeData`, start streaming, and open the app after closing it fully:

```text
event=launch stamp=4290c856-… configuration=Debug model_source=model … segmenter=5492381a83a0 reconstruction=d799d8a91f2e depth_completion=b8dcec4ab96b
```

`model_source=stub` is a build made with `make debug-stub`, whose estimates mean nothing.

A tag fixes the code, the pins and the Python tools' packages (`Tools/uv.lock`). It does not fix GRDB, the one Swift library, whose newest 7.x release is taken when a checkout is first built, nor Xcode. A tag built again later is the same code, not the same bytes.

## Roll back

Rolling back is an install of an older commit. It erases the records when the tables differ, exactly as going forward does, and going forward again would erase them once more. So run the [table check](#will-it-erase-the-records) first, with `old` the commit on the phone and `new` the one to return to.

### The whole build

```sh
git checkout phone-test-<n>
make dev DEVICE=<name>
git checkout integration
```

Read that tag's own `Makefile` if this fails. Where `make dev` asks for a tag, `make dev TAG=phone-test-<n> DEVICE=<name>` is its form. A tag whose `Makefile` has no `models` target, such as `phone-test-2`, builds without its models, and then a photo gives no estimate. Put them in from a newer checkout first: `uv run --project Tools Tools/bundle.py models --repository <the tag's worktree>`.

### Only a model

`git log --oneline -- Config/bundled.json` lists the commits that changed a pin. Take the pins of the commit or tag that had the model you want, see what the build will carry, and commit:

```sh
git checkout <commit or tag> -- Config/bundled.json Medata/Resources/FoodDatabase.json
make models
SRCROOT=$PWD Config/print-bundled.sh
```

This takes all the pins of that commit. To change one alone, edit its entry in `Config/bundled.json`. There is one food model so far: every `phone-test` tag pins `5492381a83a0`.

Then promote the result as in [Promote code](#promote-code). `make models` copies the earlier models back and removes one that is no longer listed. The food model works only with the food list it was trained for: if `git diff phone-test-<n> -- Tools/food_list.json` prints anything, roll back the whole build.

To drop a shape model without another in its place, delete its entry from `Config/bundled.json`. Estimates then use the methods that are left.

### When the tables differ

Rolling back erases the records. There are two ways round it:

- **Go forward instead.** `git revert` the faulty commit, leave the table definitions as they are, see that the table check prints nothing, and promote that. Nothing is erased.
- **Roll back, then put back the copy** made before the faulty build was installed. Records made since then are lost.

### Put a copy back

The build on the phone must have the tables the copy was made with, or it erases the copy too. Install that build, close the app on the phone, and:

```sh
xcrun devicectl device copy to --device "$PHONE" --domain-type appDataContainer \
  --domain-identifier rtob.MeData --source "$COPY" --destination 'Library/Application Support/Medata' \
  --remove-existing-content true
```

`--remove-existing-content` clears the folder first, so that no `-wal` file of the empty database is left beside the old one. Open the app and look at Records. Not yet tried on a phone, as said above.

## When a step refuses

| Message | Meaning |
| --- | --- |
| `no export report` | The run `bundled.json` names is not in the data folder. Copy it there, or set `MEDATA_DATA` |
| `not the … Config/bundled.json records` | The run was exported again after it was bundled. Bundle it again, or restore the export |
| `its export did not pass` | The converted model disagrees with the trained one ([MODEL_TRAINING.md](MODEL_TRAINING.md#the-seven-steps)) |
| `error: bundled model … missing` | A Release build made in Xcode before `make models` |
| `warning: … is not the … Config/bundled.json describes` | The copy in `Medata/Resources/` is another version. `make models` puts it right; for `FoodDatabase.json`, `git checkout Medata/Resources/FoodDatabase.json` |
