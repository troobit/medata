# Decision Log: Platform

## Quick Decisions

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| Q1 | 2026-12-04 | The visual reference (tokens, components, page designs, brand) lives in `platform/visual/` | "Design" in a spec folder then means only that spec's `design.md` |
| Q2 | 2026-12-04 | Age-based clean-up of meal artefacts is not built | Nothing needs it yet; artefacts are removed with their meal |
| Q3 | 2026-12-04 | Estimation log and Benchmark appear in Settings only while developer mode is on | Both are developer tooling owned by the training spec |
| Q4 | 2026-12-04 | Accessibility accommodations are out of scope | They add complexity for no present gain; system controls supply their own baseline, and the rest can be addressed later if needed |
| Q5 | 2026-12-04 | The router's state machine lives in the package (`Navigation`), with no SwiftUI import | Its rules can then be tested with `swift test`, without a simulator |
| Q6 | 2026-12-04 | Log fields are a closed set (id, count, milliseconds, flag, code), each under its own key or one written in the source | Logging a health value, image or credential then needs a deliberate change to the type |
| Q7 | 2026-12-04 | Medata always builds with the newest released Swift and Xcode, at the newest language mode | The app targets only the latest iOS, so nothing holds the toolchain back |
| Q8 | 2026-12-04 | Glucose is drawn in red wherever it appears: system red for `cgm` (`seriesGlucose`), a lighter red for `bgl` (`seriesGlucoseBgl`) | One colour family per kind of data, with the two provenances told apart by tint |
| Q9 | 2026-12-04 | The signing team, bundle identifiers, App Group and Keychain access group are those already registered for the earlier codebase (`rtob.MeData`) | They exist in the developer account, so no new registration or provisioning is needed |
| Q10 | 2026-12-07 | The visual files are a starting point, not a limit. The pages in `visual/pages/` hold the copy and state lists that requirements point to, and any layout the user has fixed for that screen under its own Layout heading; all other layout is left to whoever builds the screen. Tokens (`MASTER.md`) and the Apple UI kit component for each element (`components.md`) are the default; a builder may depart from them where the result is better for the user, recording a custom element with its reason and a new token in `MASTER.md` | The app is meant to be best in class and at the leading edge, and the overall look is not settled. Building on the kit is the pragmatic default, but requirements that fix every element would rule out a better design a model or variant might find; recording each departure keeps the app coherent. Where the user has tried a screen on the phone and fixed part of its layout, writing that down keeps the next build from losing it |
| Q11 | 2026-12-07 | The launchers are Capture and Log dose; there is no Log glucose launcher | User decision: a meter reading already means getting the meter out, so opening the app for it costs little, and each launcher takes a Lock Screen and Control Centre slot. Glucose entry keeps its link and its Home button |
| Q12 | 2026-12-07 | The app icon carries no badge | User decision. As a glucose value a badge shows whole numbers only, has no age and is always red; as a count it duplicates the Home card and reminders. It stays free, and glucose on the badge is the first fallback if the widget proves too stale on the phone |
| Q13 | 2026-12-08 | The developer model host is a path in the privacy table: a capture's photos, depth and lens parameters go to the developer's Mac on the local network, only with developer mode and `Model host` on. Its client sits in `RemoteEstimation`, and the Debug stub replaces both bundled models under one condition, `MODEL_STUB` | The table is the complete list of what leaves the phone. `RemoteEstimation` is already the one module besides `Glucose` allowed to make requests, and one stub flag keeps a stub build to a single fixed estimate |
| Q14 | 2026-12-18 | The app and `MedataWidgets` get the `Launchers` intents by linking the module statically; no `AppIntentsPackage` is declared or listed | Xcode 27 puts a statically linked module's intents in the target's App Intents metadata and warns that a listed package is already included. The built metadata of both targets holds all three intents |
| Q15 | 2026-12-23 | The launcher intents adopt `TargetContentProvidingIntent` and are handled in the scene with `onAppIntentExecution`, which opens the destination before the app comes to the foreground; `perform()` opens the same destination, which then changes nothing | Apple's guidance for iOS 26 and later is to configure the interface from the scene, not from `perform()` ([Directing app intents to your app's scenes](https://developer.apple.com/documentation/appintents/directing-app-intents-to-your-apps-scenes)). On iOS 27 an intent that only changed the interface from `perform()` logged `[Scene:…] delegate not invoked, but no scene captured` from `_AppIntents_UIKit` and `Throwing unknown NSError The operation was cancelled.` from AppIntents when opened from the widget. Keeping the call in `perform()` covers a run the system makes without the scene, at no cost because a second open of the same destination changes nothing (6.12) |
| Q16 | 2026-12-23 | The deployment target is the newest iOS release, point release included (27.3), and compiler warnings are errors | Until its first release Medata runs on one phone, kept on the newest iOS, so supporting an older one gains nothing. A deprecation shows only as a warning, and work done by agents has to fail its build on one to be put right in the same run. The phone must be on that iOS release before `make dev` can install a build |
| Q17 | 2026-12-24 | A database that could not be opened is tried again in the same process, at an unlock and whenever the data is needed; its file protection stays `completeUntilFirstUserAuthentication` | The file cannot be read before the first unlock after a restart. A process started then would otherwise have no data until iOS ended it, with every source stopped, `Log` on a reminder writing nothing, and the failure screen when the user opened the app. Apple rules such a launch out for Bluetooth on a phone with a passcode ([QA1962](https://developer.apple.com/library/archive/qa/qa1962/_index.html)) and for prewarming, which runs none of the app's code ([About the app launch sequence](https://developer.apple.com/documentation/uikit/about-the-app-launch-sequence)). It does not for HealthKit background delivery, background tasks and notification actions; an Apple engineer says iOS tries to avoid launches before the first unlock but does not always, and that the behaviour is not documented ([Developer Forums](https://developer.apple.com/forums/thread/760711)). Considered: ending the process so that the next launch opens the database, which the user sees as a crash; a lower protection class, which leaves the records readable on a phone nobody has unlocked |
| Q18 | 2026-12-26 | Make targets build the code that is checked out and take no tag or branch. Choosing the version is git's job, done before make is run | A target that also checks code out hides which version is built and whether a failure comes from the checkout or the build. Rejected: `make dev TAG=<tag>`, a build of the tag in a worktree of its own |
| Q19 | 2026-12-26 | The app's UI tests are a target of their own, `make test-ui`, on four copies of the simulator at once. Only they have the time limit and the one retry | One simulator takes about 77 minutes for 181 UI tests, and the rest of the tests take a few, so a change could not be checked quickly. A unit test that fails is not run again, so an intermittent failure shows |

## Decision 1: App source is laid out by page

**Date**: 2026-12-04
**Status**: accepted

### Context

Most of the code will be written by agents. The project navigator in Xcode is where a developer sees what exists and opens the source behind a screen. Source grouped by technical layer (views, view models, services) spreads one page across several folders.

### Decision

Each page of the app has one file or one folder, named as the user sees the page, holding everything only that page uses. Anything used by more than one page exists once in a shared location. Where this would force duplication or go against the platform's conventions, the source may depart from it, and the design lists each departure with its reason.

### Rationale

A developer can go from a screen on the phone to its source by name. Keeping shared elements in one place prevents the copies a strict per-page rule would otherwise invite.

### Alternatives Considered

- **Group by layer**: Rejected because finding one page's code means searching several folders.
- **Strict per-page rule enforced by a build check**: Rejected because it cannot allow the cases where the rule is the wrong structure.

### Consequences

**Positive:**

- The navigator reads as a list of the app's pages.
- Shared elements have one home.

**Negative:**

- Whether something is shared or page-owned is a judgement, and code moves when a second page starts using it.
- Departures rely on the design being kept current, not on a check.

---

## Decision 2: Records are in the device backup; credentials stay on the device

**Date**: 2026-12-04
**Status**: accepted

### Context

iOS includes an app's files in the user's iCloud or computer backup unless the app opts out, and restores stored credentials onto other devices from encrypted backups unless they are marked for one device. Medata promises that data leaves the phone only by listed paths, and it has no account or sync of its own, so the backup is the only protection against a lost or replaced phone.

### Decision

Records, meal artefacts and settings are included in the user's device backup. Credentials (LibreLinkUp account, model-provider keys) are not restored onto a different device. Capture bundles are excluded from backups.

### Rationale

Losing a phone must not lose the user's history. Credentials are cheap to re-enter and are the data most worth keeping to one device. Capture bundles run to hundreds of megabytes each and already have their own route to the developer's Mac.

### Alternatives Considered

- **Credentials restore too**: nothing to re-enter on a new phone - Rejected because passwords and API keys would travel with every encrypted backup.
- **Opt everything out of backups**: data leaves only by the export - Rejected because a lost phone would lose all history unless the user had exported it.

### Consequences

**Positive:**

- History survives a lost, reset or replaced phone.
- Credentials never leave the device they were entered on.

**Negative:**

- Health records are held wherever the user's backup is held; the privacy table lists this as a path.
- After restoring onto a new phone, the user signs in to LibreLinkUp and re-enters API keys.

---

## Decision 3: No data preservation while the app is in development

**Date**: 2026-12-04
**Status**: accepted

### Context

The storage format will change often while the app is being built. Migrations, launch checks for damaged or newer databases, and recovery paths all cost design and build effort and draw attention from the problems the app exists to solve.

### Decision

When a build's storage format differs from the stored database's, the stored data is discarded and the app starts empty. There are no migrations and no handling of damaged or newer databases. Data preservation is specified before the first public release.

### Rationale

During development the stored data does not matter, and effort spent protecting it is effort not spent on estimation, dosing and recording.

### Alternatives Considered

- **Migrations and launch checks from the start**: no history is ever lost - Rejected because it adds machinery that nothing needs yet.

### Consequences

**Positive:**

- Storage is one schema, created in one step, with nothing to maintain.

**Negative:**

- Any storage change wipes the records on every phone running the app, the developer's included.
- Migration design is owed before the first public release.

---

## Decision 4: Developer tools are a runtime switch in one shipping build

**Date**: 2026-12-04
**Status**: accepted

### Context

The developer's data-collection tools (notes, capture bundles, weighed-mass entry, the estimation log, the benchmark, developer switches) must be available on the phone used every day, running the real model at full speed. They must not be active for anyone else. Xcode's standard configurations are Debug and Release; a Debug build is unoptimised and unsuitable for daily use or for timing claims.

### Decision

Medata builds in the two standard configurations, Debug and Release. Debug exists for simulator and interface work and may use stub models. Release is both the daily build and the shipped build. The developer tools are in every build behind one Developer mode switch in Settings, off by default.

### Rationale

One Release build means what is tested is what ships, with no third configuration to keep building and no check that a second binary is free of developer code. Standard configuration names need no explanation.

### Alternatives Considered

- **A separate build without the tools (three configurations, compile-time flag)**: the tools are absent from the shipped binary - Rejected because it adds a configuration, a binary check, and a build the developer never runs daily.
- **Tools in Debug only**: standard `#if DEBUG` gating - Rejected because Debug builds are unoptimised, so the daily build would be slow and its timings meaningless.

### Consequences

**Positive:**

- Two configurations with standard names.
- The daily build and the shipped build are the same binary.

**Negative:**

- The developer tools' code, and the usage descriptions for speech and microphone access, ship in every build.
- If Medata is ever submitted to the App Store, the switch must be visible and described in the review notes: guideline 2.3.1 forbids hidden or undocumented features.
- Any user can turn developer mode on; capture bundles then take hundreds of megabytes each.

---

## Decision 5: One app target for screens, one local package for everything else

**Date**: 2026-12-04
**Status**: accepted

### Context

The project navigator must read as the app's pages (Decision 1). Separately, some code must be kept apart: estimation may not call the network or depend on glucose or dosing, and the Mac-side harness must call the same estimation code as the phone.

### Decision

Screens live in the `Medata` app target under `Pages/` and `Shared/`. All other code lives in one local Swift package, `MedataKit`, with one module per spec plus the shared modules the design lists (`Platform`, `Tokens`, `Navigation`, `Launchers`, `WidgetShared`) and an umbrella module for what spans them. The package builds for iOS and macOS.

### Rationale

Package modules make the dependency rules something the compiler enforces. Package tests run in seconds without a simulator, and the Mac tools can link the same modules.

### Alternatives Considered

- **A single app target with folders**: simplest to look at - Rejected because boundaries would be convention only and every test would need the simulator.
- **One package per spec**: stronger isolation - Rejected because six packages add manifests and navigator clutter for no further guarantee.

### Consequences

**Positive:**

- Forbidden dependencies fail to compile.
- Fast tests for all non-interface code.

**Negative:**

- Types the app uses from the package must be declared `public`.
- Code in the package cannot use SwiftUI previews of app pages.

---

## Decision 6: The database stays in the app's own container

**Date**: 2026-12-04
**Status**: accepted

### Context

The widgets need the current glucose reading. They could read it from the database, which would then have to live in the container shared with the widget extension, or from a small snapshot the app writes for them.

### Decision

The database lives in the app's own container and only the app process opens it. Widgets read a snapshot from the shared container, and a widget that fetches readings itself ([glucose 11.5](../glucose/requirements.md#11.5)) adds them to that snapshot; the app stores them as records when it next runs. The glucose spec defines the snapshot. This rule limits where the file is, not what a widget may show or do.

### Rationale

A SQLite file open in a shared container can get an app terminated when it is suspended while holding a lock, and needs cross-process coordination. With a single process there is no coordination and no second reader of the schema.

### Alternatives Considered

- **Database in the shared container, read by widgets**: widgets could query anything - Rejected because of the suspension-lock terminations and the coordination it requires.

### Consequences

**Positive:**

- One process owns the database; migrations cannot race with a widget.

**Negative:**

- A widget can show only what the snapshot carries, so anything a widget is to show must be put there.

---
