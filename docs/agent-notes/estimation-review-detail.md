# Estimation: the review, the change-food sheet, meal detail and the capture settings

Two pages show a meal: the review, straight after a capture and before anything is stored, and meal detail, opened from Records or the Graph. Both show the photo with the foods outlined, the total, and a row for each food whose name and grams can be corrected. This note also covers the change-food sheet and the Capture page of Settings. App sources: `Medata/Pages/Capture/MealReview/`, `Pages/ChangeFood/`, `Pages/MealDetail/`, `Pages/Settings/Capture/`, `Shared/Components/` (`MealContent`, `GramEditing`, `TotalBlock`, `FoodRow`, `OutlinedPhoto`, `MealMarkers`), `Shared/Formatters/MealText.swift` and `App/MealServices.swift`. Package: `Estimation/Meal/Shortlist.swift` and `MealStore.recentChoices`. Tests: `ShortlistTests` in the package, `MedataTests/MealTextTests`, `GramEditingTests`, `OutlinedPhotoTests` and `CaptureModelTests`, and `MedataUITests/MealReviewTests`, `ChangeFoodTests`, `MealDetailTests` and `CaptureSettingsTests`. The rules are [estimation 9 to 11](../../specs/estimation/requirements.md#9-meal-review) and [13](../../specs/estimation/requirements.md#13-settings).

Numbers such as 11.3 below are criteria of that spec, and `Q` numbers rows of its [decision log](../../specs/estimation/decision_log.md).

## Shape

- `MealContent` is the list both pages share: photo, total block, the page's own rows (the review's `Record`), signals, food rows, `Add a food`. It owns the selection and the three sheets (`doseWorking`, `changeFood`, `addFood`). A page gives it a `MealEditor`, a `SuggestedDoseModel`, the dose's subject and the open gram editor.
- Every correction goes through `MealEditor.apply(_:failed:)` (an extension in `MealContent.swift`). A write that throws sets `FailedCorrection`, `.row(n)`, `.add` or `.meal`, and `Couldn't save` shows beneath that row, `Add a food` or the total block. A food that could not be added has no row to show it beneath. The next correction that is written clears it.
- `MealServices` is made once in `AppData.init` and reaches the pages through the environment, as an optional: it is nil when the database or the food database did not open, and the capture page then pushes no review.
- `CapturePage` takes `recorded`, which `RootTabs` supplies: it calls `EntryServices.offerBolus`. The page tells the attempt observers before it.
- The review is given `.id(attempt)`, so a retaken capture starts with a new editor.
- The review hides the back button. `Retake` and `Discard` are in its menu, and `Close` on the cover drops the draft.
- `SaveButton` dismisses after the write. On the review that pops a page the flow has already left, which does nothing.

## Photo and outlines

- `PhotoOutlines` traces each food once, when the page is made. A food is outlined by the class of its estimated food, so a change of food keeps its outline. `PhotoOutlines.of(_:)` makes the `ShownOutlines` of the rows the page shows, all in photo pixels: merged rows are traced again over their parts' classes, and a remote model's polygon is joined to its row with `Path.union`. `OutlinedPhoto` holds the result and makes it again only when the rows' parts change, not for each redraw or key typed.
- The selection is the number of the part tapped, not of the row. `ShownOutlines.row(holding:)` gives the selected row, `partLines` the lines between its parts and `dimming` the layer over the rest. `OutlinedPhotoTests` reads that layer as rows of `#`.
- Known limits: where a remote model's outline partly overlaps the selected food, the dimming can leave the outside part of it clear, and the badge of a concave remote outline can fall outside it.
- A photo's display orientation is written into the HEIC's image properties by `PhotoEncoder.heic(_:orientation:)`, and read back with `Orientation(ofPhoto:)`. A recorded meal has no other record of it. An upright photo (the fixed frame's) is written with no orientation, so its file has no metadata block at all; a turned one has an Exif block holding only the orientation.
- `UIImage(mealPhoto:)` applies that orientation. `OutlinedPhoto` is given the same orientation to place the outlines, which are in sensor pixels.
- The `Canvas` is not in the accessibility tree. `OutlinedPhoto` is one element whose value reads `outlined 1 3 4, selected 1, 2 parts`, the last only while the selected row is merged, which is what the UI tests check.
- The photo row has a fixed height of six `Spacing.xxl`. `containerRelativeFrame` in a `List` row measured the row, not the list, and drew the photo a few points high.

## Rows

- A `FoodRow` holds three controls: the name (opens the sheet), the amount (opens the gram editor) and the stepper. They work separately because the row's button style is `.borderless`.
- `MealContent` makes one `FoodRow` for each `MealState.ShownRow`. An action on it goes to `MealEditor.apply(_:closing:failed:)` as one change for each part, and `Couldn't save` shows beneath the shown row that holds the row the first change names.
- Known limit: of two rows left split, once one is removed the other no longer counts as split, so a third row of the food merges with it.
- A caption's words are a line each: joined on one line, `2 merged · estimated 148 g` takes the width the amount needs, and `spoons` breaks inside the word. From xxLarge text the amount stands beneath the name.
- A stepper that leaves the whole grams as they are writes no correction, so at 0 g it adds nothing. The gram editor writes none where the field is untouched, empty or back at the grams it opened with.
- `Keep <estimated name>` shows when the row is not merged, its current values differ from its estimated ones and the estimate's row came from the device.
- `Not in the database` is disabled until something is typed in the search field.
- `FoodSearch` is the list of both sheets. The change-food sheet's `header` holds the shortlist and the actions; while something is typed only `Not in the database` is left of it, because five shortlist foods and the actions fill the screen down to the keyboard. XCTest scrolls to a button before it taps it, so a UI test that taps a food by its element passes with the food under the keyboard; `testWhileSearchingTheFoodsFoundAreAboveTheKeyboard…` compares frames and taps a point of the screen.
- Rounding and copy are in `MealText`; `QuickAddName` is beside it. `Save as quick-add` stores the name and the total only, with no macros (records 4.7). `QuickAddName` cuts the name to `Presets.nameLimit`, and the alert, `quickAddAlert` in `Shared/Components`, is shared with Records ([records-timeline.md](records-timeline.md#the-page)); its `Save` is disabled while `Presets.validated` refuses the preset, so a save cannot fail unseen.

## The gram editor

- It is a `NumberField` row beneath the food's row. `Add a food` opens it on the new row, or on the merged row the food joined, with the whole amount.
- The page holds it (`GramEditing?`), not the row: a list lets go of a row that leaves the screen, and leaving the page does not take the number pad from the field first, so a field that stored its own number would lose it.
- `GramEditing` keeps the state it was opened in and shares what is typed among the parts from that, so a `0` or `1` typed on the way does not lose their proportions.
- What is typed is in no correction until the editor closes. The rows, the totals, the dose and `Record`'s label read `MealEditor.state(with:)`, which counts it. `MealEditor.state` and `corrections` do not have it.
- `MealEditor.close(_:failed:)` closes the editor and applies what was typed. It runs before anything that changes the meal, reads its corrections, or opens a sheet or another row's editor, and as meal detail disappears or goes to the background with the app; `apply(_:closing:failed:)` is that and a change. An entry a page adds has to call it too, as `Weighed mass` does ([training-record.md](training-record.md)). `Retake`, `Discard` and `Delete` drop what was typed.
- Where the typed grams could not be written, the change after them is not made, so `Couldn't save` stays beneath their row.
- A field that loses the number pad closes the editor only while it is still its own row's, so one that reports it late cannot close the next row's. No test holds this: `testOpeningAnotherRowsGramEditorKeepsWhatWasTyped` passes on iOS 27.3 without the check.
- The app leaving the foreground does not take the number pad from the field. Meal detail closes the editor itself when the scene phase becomes `background`, so what was typed is written before the system can end the app, and on the way back the editor is closed. The review leaves its editor open with what was typed: its meal is stored only by `Record`, so there is nothing to write.
- The list builds only the rows on screen. An editor that opens below them would have no field, and so no number pad, so `MealContent` scrolls the list to the editor's row as it opens, and the field takes the number pad as it appears. The list keeps a focused field above the pad but not above the pad's `Done`, which covers the number, so `MealContent` scrolls the row to the middle again once the pad is up. Before that there is no room below the last row to do it.

## Shortlist

- `MealStore.recentChoices(forEstimated:)` reads `food` corrections by the user joined to `meal_food` on the row's number, newest first. An estimated `Unknown food` is a NULL `food`.
- `Shortlist.make(for:in:store:db:)` is what the app calls; the form that takes `recent` and `others` is pure. A read that throws leaves the segmenter's other foods.
- An added row was not estimated, so it has no recent choices and no other foods and its shortlist is empty. `recentChoices(forEstimated: nil)` means choices made for estimated `Unknown food` rows (and model-made rows with no closest food), so it must not be asked for an added row.

## Meal detail

- The page reads the meal through `MealStore.observe` and makes its editor at the first value. A later value goes to `MealEditor.take(meal)`, which takes it only when it holds a correction the editor lacks: one made on the same meal's detail on the other tab (11.3). A value whose corrections are a prefix of the editor's was read before its own latest write and is passed over. Nil means the meal was deleted and the page pops.
- `corrected` (11.5): a removed row, a row the user renamed away from the estimate, and an amount the user set that differs from the estimate, whoever named the food after it. Amounts are judged by the sum over the rows of one food, merged or split, as the caption `estimated N g` is, because the parts' own rounding can differ from it either way. A food the user added counts while it stays; one a model added, which always has an outline, counts once the user has changed or removed it.
- `Delete` only calls `RecordDeletion.delete`; the observation's nil is what leaves the page.
- The Records row and the Graph's row take `corrected` and the tag from the event's `detail` keys through `MealMarkers(event)`, drawn by `RecordRow` after the value. A row's accessibility label is then `<value>, corrected, <date and time>`.

## Settings

- `CaptureSettingsPage` binds the path with `@AppStorage("capturePath")`. `CaptureModel.appeared()` reads the stored path, so a change shows at the next opening.
- `EstimateOrderSetting.inEffect` gives the list: the stored names, or the methods of the build's order for the selected path, each followed by the methods of `StandardVolume.table` it lacks, so a method added to the table shows here. `estimateOrder` is written only by a move and removed by `Reset`.
- The two developer switches show only while developer mode is on. `CaptureModel.settingsNow()` and `AppModels.capture` combine each with `DeveloperMode.isOn`.

## Debug options and UI tests

- `MEDATA_CAPTURE=unknown` makes the disc `Unknown food`; `plate` gives four separate discs (white rice, chicken, milk, `Unknown food`) and a patch of unsupported liquid, each food measured at 60 cm³ plus 20 for each number by `depth`. `plate` replaces the volume step's result, because the fixed frame's depth map has a dome only at the centre.
- `plate` shows three signals. The calibration signal never shows on a stub meal, and `Made without measurements` needs a remote answer after a refusal or an error (`MEDATA_CAPTURE=remote-on,refuse-noScale`).
- `MEDATA_REFUSE_INSERTS=<tables>` makes inserts into those tables fail: `meal` for `Record`, `meal_correction` for a correction in meal detail.
- Identifiers ending in `<n>` have the shown row's number, so a merged row's are its lowest part's. `Merges with row N` is the value of `Food.<key>`, `Shortlist.<position>`, `KeepEstimate` and `NotInDatabase`; the label stays the food's name.
- With `MEDATA_CAPTURE=plate`, rows merge by changing chicken (2) to white rice (1). `plate,remote-on,remote-first` merges all four by the stub model's one name, with no correction by the user. A test of a write that fails on a merged row records the meal first and launches again with `MEDATA_REFUSE_INSERTS`, because `Record` writes the review's corrections too.
- `MealTestCase` is the base class of the four UI test classes. A recorded meal with a total suggests a dose, so the insulin sheet opens after `Record` (dosing 8.6); `mealRow` closes it before it goes to Records.
- A UI test removes a meal's `top.mask.png` or `top.heic` from its own data directory to meet a meal with no mask or no photo.
- Identifiers: `MealReviewPage` and `MealDetailPage` (collection views), `MealRecord`, `MealTotal`, `MassLine`, `CorrectedMarker`, `ModelTag`, `PlaceholderEstimate`, `EstimatedTotal`, `CaptureLine`, `OutlinedPhoto`, `PhotoPlaceholder`, `SignalRow.<signal>`, `FoodRow.<n>`, `FoodAmount.<n>`, `FoodCarbs.<n>`, `FoodVolume.<n>`, `FoodStepper.<n>-Increment`, `FoodRestore.<n>`, `FoodSplit.<n>`, `FoodMerge.<n>`, `GramEditor`, `CouldntSave.<n|add|meal>`, `AddFood`, `MealMenu`, `ChangeFoodSheet`, `Shortlist.<position>`, `Food.<key>`, `NotInDatabase`, `KeepEstimate`, `RemoveFood`, `AddFoodSheet`, `CapturePathSetting`, `EstimateOrder.<method>`, `EstimateOrderReset`, `ObliqueTiltUnlockedSwitch`, `DepthSensorOffSwitch`.
- A meal event with no row in `meal` (the debug seed's meals) shows an empty page and is not popped: only a meal that was shown and then is no longer stored counts as deleted.
