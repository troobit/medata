# Settings, Developer and About

The pages under `Medata/Pages/Settings`. The rules are in `specs/platform/design.md` (App target) and `specs/platform/visual/pages/about.md`.

## Settings

- `SettingsPage` owns the tab's `NavigationStack`. Its rows are the cases of the private `Row` enum, in the order they show; the two developer rows are filtered by `DeveloperMode.isOn` on every body evaluation.
- Each pushed page is one file named as the page inventory names it (`Glucose.swift`, `About.swift`), holding a type with a longer name (`GlucoseSettingsPage`, `AboutPage`), because `Capture` and the like would clash with other names.
- The pages other specs own are empty: their title as text, with the identifier `page.settings.<row>`.
- Export is a `Button` with an empty action, disabled. Records replaces the action and removes `.disabled`.
- Rows carry the identifiers `settings.<row>`; the list carries `page.settings`. The identifier on a `List` lands on the collection view and leaves the rows' own identifiers alone.

## Developer

- The size is read from `collectedBytes()` when the page appears and after a delete, and held in `@State`: collectors are not observable.
- A delete that throws is not reported; the size shown afterwards is what remains.
- Nothing registers a collector yet, so the size is always zero.
- The developer settings of training and estimation are further `Section`s of the page's `List`, at the marked comment.

## About

- `AboutPage(records:status:)`. `attributions`, `method` and `processingLine` are plain properties, which is what `MedataTests/AboutTests.swift` reads.
- `SettingsPage` passes `[]` and `.off`. Training supplies the records and estimation the status by changing that one call.
- An attribution line is a source's `attribution`, or `<name> — <licence>` when that is empty. A line two records share shows once.
- A record's `note` (`licence not recorded`) is shown as it is. `about.md` words it `Model — licence not recorded` or `Food database — licence not recorded`, but a `LicenceRecord` does not say which it belongs to; whoever supplies the records has to carry that.
- The processing line with remote estimation off is `All processing is on-device where possible.`, the wording of requirement 8.3 and `about.md`.
- `LicenceRecord` mirrors the JSON the training tools write (`sources`, `strictest`, optional `note`).

## UI tests

- The Debug-only launch argument `-freshDefaults YES` removes the app's stored defaults before `DeveloperMode` is created, so a test starts with developer mode off. Passing `-developerMode NO` instead would not do: an argument overrides the stored value, so the switch could never be seen to turn on.
- A switch in a list row is tapped through its inner switch element; a tap on the row's centre does not always toggle it.
