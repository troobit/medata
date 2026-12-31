# Medata Trial: a second copy of the app for trying builds

Medata Trial is the same app installed a second time on the phone, under another name, with records of its own. Any build can be tried in it, and nothing it does reaches the records a dose is worked out from.

This page says why it exists, how to put a build in it, and how it is kept apart from Medata. It is in three parts, each for a reader who wants more than the one before.

## In plain words

**What it is.** Two icons on the Home Screen: `Medata`, which you rely on, and `Medata Trial`, which you can break. They are the same code. iOS treats them as two unrelated apps, so each has its own records, its own settings and its own answers to "allow the camera?".

**Why it exists.** Three things can go wrong when an unfinished build is installed over Medata:

| Risk | What the trial copy does about it |
| --- | --- |
| A build whose tables differ erases the records ([RELEASE.md](RELEASE.md#will-it-erase-the-records)) | It erases the trial copy's records, which nobody needs |
| A test writes a dose or a meal that was never taken | It is written to the trial copy, and no dose is worked out from it |
| A fault stops the app opening | Medata still opens |

**When to use it.** For any build that is not yet trusted: a branch, one of two versions being compared, a spoken dose said to Siri, a run that takes estimates with nobody at the phone. A build goes over Medata itself only by the steps of [RELEASE.md](RELEASE.md#promote-code).

**What it costs.** About 2 GB on the phone, and each permission is asked for again.

## Put a build in it

The phone is unlocked and on its cable. `you` below is the phone's name in `xcrun devicectl list devices`.

1. **Check out what you want to try**, a branch or a tag:

   ```sh
   git checkout <branch or tag>
   git log --oneline -1          # the commit you mean to try
   ```

2. **Build it as the trial copy and install it:**

   ```sh
   make models
   xcodebuild -quiet -project Medata.xcodeproj -scheme Medata -configuration Debug -derivedDataPath .build/DerivedData/Trial \
     -destination 'platform=iOS,name=you' -allowProvisioningUpdates MEDATA_BUNDLE_ID=rtob.MeData.Trial MEDATA_NAME='Medata Trial' build
   xcrun devicectl device install app --device you .build/DerivedData/Trial/Build/Products/Debug-iphoneos/Medata.app
   ```

   The first build takes about eight minutes and a later one about two. The app is installed, not opened.

3. **Confirm which build it is.** In Medata Trial, **Settings > About** shows the build's stamp, which starts with the commit of step 1.

One trial copy is on the phone at a time. Installing another build over it keeps its records, unless the tables differ, and keeps its permissions. To compare two builds, install one, try it, then install the other.

**To read what it recorded**, pull from it by its identifier, into a corpus of its own so that its captures are not mixed with Medata's:

```sh
medata() { swift run --package-path Tools/medata medata "$@" --corpus /tmp/trial-corpus; }
medata corpus init                                   # once
medata pull --app rtob.MeData.Trial --device you
```

**To remove it**, delete Medata Trial from the Home Screen. Its records and permissions go with it.

`make test-phone` and `make test-siri` build and install the trial copy themselves, in the same way ([CHECKING_ESTIMATES.md](CHECKING_ESTIMATES.md), [VOICE.md](VOICE.md)).

## How it is kept apart

iOS gives each app a folder, a set of preferences and a set of permissions, all found by the app's bundle identifier. Medata is `rtob.MeData`; the trial copy is `rtob.MeData.Trial`. Nothing more than that makes them two apps.

The project spells neither the identifier nor the name out. Both come from two build settings in `Config/Debug.xcconfig` and `Config/Release.xcconfig`:

| Setting | Medata | Trial copy |
| --- | --- | --- |
| `MEDATA_BUNDLE_ID` | `rtob.MeData` | `rtob.MeData.Trial` |
| `MEDATA_NAME` | `Medata` | `Medata Trial` |

Everything else is written in terms of them, so the two words on the `xcodebuild` line change all of it at once:

| What | Written as | Trial copy's value |
| --- | --- | --- |
| The app's identifier | `$(MEDATA_BUNDLE_ID)` | `rtob.MeData.Trial` |
| The widgets' identifier | `$(MEDATA_BUNDLE_ID).MeDataWidgets` | `rtob.MeData.Trial.MeDataWidgets` |
| The name under the icon | `$(MEDATA_NAME)` | `Medata Trial` |
| The link scheme | `$(MEDATA_NAME:lower:rfc1034identifier)` | `medata-trial` |
| The App Group and Keychain group it is entitled to | `group.$(MEDATA_BUNDLE_ID)`, `$(MEDATA_BUNDLE_ID).shared` | its own |

Automatic signing registers the trial copy's identifiers with Apple and gives it every capability Medata has, with nothing done by hand. It builds into `.build/DerivedData/Trial`, so it does not undo the build in `.build/DerivedData`.

There is no second target and no third configuration. Either would have to be kept in step with the first by hand; two settings cannot fall out of step.

## What is shared, and what to watch

| Thing | Shared with Medata? | What follows |
| --- | --- | --- |
| Records, settings, quick adds, captures, notes | No | The trial copy starts empty. Developer mode is switched on in it separately |
| Camera, microphone, speech, location, notifications | No | Each is asked for once in the trial copy, and only a tap on the phone answers. A run with nobody at the phone waits until someone does |
| Keys for remote estimation and FoodData Central | No | `Credentials.accessGroup` names Medata's Keychain group in code, and the trial copy is not entitled to it, so it cannot read Medata's keys |
| The widgets' and controls' shared container | No | `GlucoseSnapshot.group` names Medata's group in code, so the trial copy's widgets have nothing to show |
| Apple Health | **Yes** | Health belongs to the phone, not to an app. The trial copy reads the same glucose Medata does. It asks to read only, and writes nothing there |
| Links | No | `medata://` opens Medata and `medata-trial://` the trial copy. With one scheme iOS could open either |
| Siri | **Both are offered** | Each copy gives Siri the same actions. With Medata Trial on screen, a request that names no app has reached it; with neither on screen it can go to either, or to another app. Bring Medata Trial to the front, or say its name ([VOICE_CHECKS.md](VOICE_CHECKS.md)) |

Three more things to know:

- **Check the commit before trusting what you see.** A tag made with `git -C <another checkout> tag <name> HEAD` names that checkout's commit, not the one you are standing in. A trial copy built from a wrong tag is the old app, and looks like a feature that does not work. Step 3 above is the check.
- **The signature ends**, up to a year ahead, as Medata's does ([RELEASE.md](RELEASE.md#debug-or-release-on-the-phone)). The trial copy then does not open until it is built again.
- **It is a Debug build**, so the `MEDATA_…` variables that tests start the app with act in it. They act only when the app is started from a Mac.

How the build is set up is in [the build notes](agent-notes/platform-build.md#the-trial-copy), and what `make test-phone` does with the trial copy in [the trial copy's notes](agent-notes/training-trial-copy.md).
