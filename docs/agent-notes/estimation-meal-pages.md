# Estimation: meal review, meal detail and Settings › Capture

How `specs/estimation/tasks.md` tasks 18–21 (phase `Review, meal detail and settings`) are built, and what is not obvious from the code. App sources: `Medata/Pages/Capture/MealReview/`, `Medata/Pages/MealDetail/`, `Medata/Pages/ChangeFood/`, `Medata/Pages/Settings/Capture/`, and the shared pieces in `Medata/Shared/` (`MealServices`, `Formatters/MealFormat`, `Components/OutlinedPhoto`, `TotalBlock`, `SignalRow`, `FoodRow`, `MealFoodRows`). The record behind them is in [estimation-meal-record.md](estimation-meal-record.md); the capture page in [estimation-capture.md](estimation-capture.md).

## Shared pieces

- `MealServices` is what both pages read and write through: the store, the recorder, the artefact store, `RecordDeletion`, presets, the dose loader, observers and the clock. `MedataApp` makes it only when the food database loaded; `RootTabs` passes it to the capture page, Records and the Graph as an optional.
- `MealFormat` and `QuickAddName` are `nonisolated` enums, so Swift Testing calls them off the main actor. Amounts round to halves of a serving (`½` glyph) and are singular for one or two halves.
- `OutlinedPhoto` draws in a `Canvas`: the photo turned by `displayOrientation` (photos, masks and outlines stay in sensor orientation), an even-odd scrim over everything but the selected food, white outlines (40 % for removed foods) and badges. A tap is mapped back through the inverted transform to `PhotoOutlines.food(at:)`. Accessibility value: `food N selected`, `none selected`, or `no photo` for the placeholder.
- `PhotoOutlines` outlines only foods with a volume; the class index comes from the food's key, or `Unknown food`'s. A nil mask gives the photo with no outlines.
- `FoodRow`: the name is a button (`FoodName.N`, label `N Name`) that opens the change-food sheet; the amount is a button (`FoodAmount.N`) that opens the gram editor (`FoodGrams.N`, a `NumberField` with maximum 9,999). The stepper's closures are nil at 0 and 9,999, which disables its buttons. An `Unknown food` row with no amount shows its volume in cm³ and has no stepper; a removed row is dimmed and has no stepper.
- The gram editor's state is `GramEditing` (row number and `NumberEntry`), held by the page, not the row. The page's `state` folds what is typed in as one more `amount` change, so the row, the total, `Record N g` and the dose follow each key. Closing the editor makes it a real correction: the number pad's `Done`, opening another row's editor, any other change, `Use <model tag>`, `Record`, and leaving meal detail (`onDisappear`). A change made while the editor is open is applied after the typed grams, so a stepper or portion change starts from what was typed. A row's field also loses focus when another row's editor opens; `editingEnded` acts only while its own row is the one being edited.
- `MealFoodRows` adds trailing swipe actions: `Remove` (`role: .destructive`), or `Restore` on a removed row, with `allowsFullSwipe: false`.
- `SaveButton` takes an optional `close`: the review closes the cover through the flow, because the environment's `dismiss` would pop the review, and popping it is `Retake`.

## Meal review

- The page holds a `MealEditor` over the draft and applies corrections synchronously. `Record` writes through `MealServices.record`; on success `closeAfterRecord` sends `recorded` to the flow, tells the observers in a detached task and gives the shell the meal's identifier, through which dosing opens the insulin sheet.
- The toolbar `Menu` (`MealMenu`) holds an inline `Picker` for the portion, `Save as quick-add`, `Retake`, `Discard` and an empty `Weighed mass` slot. A toolbar menu drops `.accessibilityValue`; the selected fraction is read as the picker button's `isSelected`. While the menu is open `MealMenu` is not in the accessibility tree; `closeMenu()` taps the navigation bar.
- Debug launch environment: `MEDATA_ESTIMATE=meal=four` reshapes the stub estimate into four foods (white rice, boiled potato, milk measured as a liquid, `Unknown food`) by splitting the rice pixels by quarter about their centroid, with unsupported liquid seen and the models' source `bundled`, so every signal shows at once and the meal is not a stub. `meal=unknown` gives one `Unknown food`, so the meal has no total. `MEDATA_REFUSE_WRITES` (table names) adds `TEMP` triggers that abort inserts; `MEDATA_DROP_FILES` (file names) removes a meal's files after it is recorded.

## Change-food sheet and `Add a food`

- `ChangeFoodSheet(purpose:state:meals:change:)`, presented with `.pageSheet` inside a `NavigationStack`; `Purpose` is `.change(rowNumber)` or `.add`. The presenter sets the purpose and `isPresented` in one step and names the purpose in the content closure's capture list, or the sheet shows the previous purpose.
- `FoodSearch` is the reusable part (training's weighed-mass page presents it): a `List` with `.searchable`, `All foods` sorted by name and filtered with `localizedStandardContains`, an optional `leading` shown only while the search field is empty and a `trailing` given the typed text. In the change sheet the leading part is the shortlist and the trailing part is `Not in the database` (disabled while nothing is typed) and, while nothing is typed, `Remove` or `Restore` and `Keep <estimated name>` (offered when the row's current values differ from its estimated ones).
- The shortlist is read in the sheet's `.task` (`MealStore.recentChoices`, then `Shortlist.make`); a failed read gives the suggestions alone. The stub's white rice ranks every other solid level, so its suggestions are the first five solid foods in list order.
- An added row opens with its gram editor: the page sets `editing` to a `GramEditing` for the new row when the `add` change is applied (meal detail: when the write returns). The `NumberField` takes focus on appear even while the sheet is still closing.
- Identifiers: `ChangeFoodSheet` (the list), `ShortlistHeading`, `Shortlist.<position>`, `AllFoods.<key>`, `NotInDatabase`, `RemoveFood`, `RestoreFood`, `KeepEstimate`, `ChangeFoodClose`, `AddFood`.

## Meal detail

- `MealDetailPage(meal:meals:)` observes `MealStore.observe` and shows `MealDetail` once the meal is read. An event with no meal (the Debug seeds) or no `MealServices` shows an empty `List`, so the page is always `collectionViews["MealDetailPage"]`. When the observation turns nil after a meal (it was deleted), the page dismisses itself: `Delete` only deletes.
- `MealDetail` keeps its `MealEditor` in `@State` and makes a new one only when the observed corrections differ from the editor's, which only another writer can cause; its own writes are already in the editor whichever arrives first.
- A correction is written by `MealEditor.append` in a `Task`. Where the gram editor was open, its grams are written first and the change after them; a throw stops there. A throw shows `Couldn't save` beneath the row (`Change.row`), beneath the total for `portion`, or beneath `Add a food` for an `add`.
- The photo and mask are read from `ArtefactStore` in `.task`: `top.heic` and `top.mask.png`, the mask through `FoodMask(png:photoWidth:)`. A missing or unreadable file leaves the placeholder, or the photo without outlines.
- The suggested dose is `SuggestedDoseModel` with `.at(LocalInstant(of: event))`; the `Subject` uses the meal's own identity and time so dosing does not count it twice.
- `Placeholder estimate` shows beside the total when `estimate.stub` (any model's source is `stub`); the review never passes it.
- Records rows and the Graph's day list draw `RecordRow(event)`, whose value is `EventValue`: the value line, and for a meal `MealMarkers` from the event's `detail` keys `corrected` and `tag`. The row's combined accessibility label therefore contains `corrected` and the tag.
- Identifiers: `MealDetailPage`, `MealEstimatedTotal`, `MealCaptureLine`, `MealPlaceholder`, `MealCorrected`, `MealModelTag`, and the shared ones above.

## Settings › Capture and the developer switches

- `UserDefaults` keys are statics on `CaptureModel`: `pathKey` (`capturePath`), `orderKey` (`estimateOrder`), `obliqueTiltKey` (`obliqueTiltUnlocked`), `depthSensorOffKey` (`depthSensorOff`).
- `CaptureSettingsPage(order:)` binds the path with `@AppStorage` and lists `EstimateOrder.methods(for:userOrder:methods:)` for the chosen path: the order in effect with blends and remote entries left out, then the methods it lacks.
- The list holds only the methods the build carries, `StandardVolume.carried` (the names of `MethodRow.table`), not the six of the default order: `depth`, `fused`, `scaled`, `card`, `stereo` and `own`. `CaptureSettingsTests` names that list, so adding a row to the table means changing it there. Edit mode is always active through `.environment(\.editMode, .constant(.active))`, so rows drag at once; a move writes the whole list of method names, and `Reset` removes the key. `CaptureServices.order` is the bundled order (the build ships none, so the default).
- `CaptureModel` reads `estimateOrder` at each shutter tap into the tap's `userOrder`, and sets `obliqueTiltUnlocked` on every set of readings and at the tap to `DeveloperMode.isOn && obliqueTiltUnlocked`. `CaptureServices.developerMode` is the app's instance.
- The Developer page shows `Oblique tilt unlocked` (`ObliqueTiltUnlocked`) and `Depth sensor off` (`DepthSensorOff`) in a `Capture` section only while developer mode is on. `FixedFrameSource.fromEnvironment(depthSensorOff:)` honours `Depth sensor off` as `CaptureSession` does, so the simulator can show it: a meal taken with it on has no `top.depth`.
- On the simulator the oblique photo is always on target, so `Oblique tilt unlocked` has no visible effect there; `CaptureModelTests` checks it reaches the capture settings only while developer mode is on.

## Tests

- `MedataTests/MealFormatTests` (formatters), `CaptureModelTests` (the user's order and the tilt switch at the shutter tap).
- `MedataUITests/MealReviewTests`, `ChangeFoodTests`, `MealDetailTests`, `CaptureSettingsTests`; helpers in `MealPages.swift` (`meals(directory:environment:)`, `openCapture`, `takeMeal`, `recordMeal`, `chooseFromMealMenu`, `closeMenu`, `openChangeFood`, `searchFoods`, `clearSearch`, `scrollSheet(to:)`, `foodRowNumbers`, `openMealDetail`). `AppDatabase.texts(_:)` reads a column as text, for correction payloads and meal columns.
- A reorder handle is dragged by coordinates at the row's trailing edge (`press(forDuration:thenDragTo:withVelocity:thenHoldForDuration:)`).
