# Components

The starting point for every UI element: the [Apple iOS 27 UI Kit](https://www.sketch.com/s/04c24d8b-38fb-4afb-8836-36617e022f02/components) component it is built from by default ([platform 9.3](../requirements.md#9.3)). A custom element that serves the user better is allowed and is added to the custom table below with its reason. Kit paths are the kit's own symbol paths, Dark variants. When the app moves to a new iOS release, this map moves to that release's kit.

## Navigation and structure

| Medata element | Kit component | SwiftUI |
|---|---|---|
| App navigation: Home, Graph, Records, Settings; Capture apart | `Tab Bars/iPhone` (Default, Prominent Tab) | `TabView`, `Tab`; Capture as the prominent tab |
| Close on the capture cover | `Toolbars/iPhone/Top - Standard`, glass Close button | `ToolbarItem(placement: .cancellationAction)` |
| Push and back (Records or Graph → meal detail) | `Toolbars/iPhone/Top - Standard` | `NavigationStack` |
| Sheets (entry, Intake, change food, Graph options) | `Sheets/iPhone` (Medium Detent, Large Detent) | `.sheet`, `.presentationDetents` |
| Sheet close | `Sheets (iPhone)/Buttons/Close Button` | `.cancellationAction` |
| Sheet save (`Save 12 U bolus`, `Save 62 g`) | `Buttons/Large/Glass Prominent`, pinned at the sheet's bottom, accent-tinted | `.buttonStyle(.glassProminent)` |
| `⋯` menus | `Menus` | `Menu` |
| Delete confirmations | `Alerts`, `Action Sheets` | `.confirmationDialog`, `.alert` |
| Empty states (`No records`) | `Examples/Empty State`, title only | `ContentUnavailableView` |
| Permission notice (`Camera access denied` with `Open Settings`, `No data received`) | `Examples/Empty State`, title with a neutral glass button | `ContentUnavailableView` with actions |
| Loading, except while estimating | `Progress Indicators` (Indeterminate Spinner) | `ProgressView` |
| Scroll edges | `Scroll Edge Effect` | system default |

## Controls

| Medata element | Kit component | SwiftUI |
|---|---|---|
| Primary action (`Record 47 g`) | `Buttons/Large/Glass Prominent`, accent-tinted | `.buttonStyle(.glassProminent)` |
| Secondary actions (`2-view`, `Retake`, `Retry`) | `Buttons/Regular/Glass` or `Glass Prominent`, neutral | `.buttonStyle(.glass)` / `.glassProminent` |
| Destructive actions (`Delete`, `Remove`) | `Buttons/…/Destructive`, `Lists/Buttons` (Destructive) | `Button(role: .destructive)` |
| Capture path `1-VIEW` / `2-VIEW` | `Segmented Controls/Glass` | `Picker` with `.segmented` |
| Note affordance, over every screen in developer mode | `Buttons/Regular/Glass`, symbol only: `square.and.pencil` | `UIButton` with the `glass()` configuration, in the note's own window |
| Torch on the capture screen | `Buttons/Regular/Glass` as a toggle, symbol only: `flashlight.off.fill`, `flashlight.on.fill` while on | `Toggle` with `.button` style and `.labelStyle(.iconOnly)`, labelled `Torch` |
| Scale Auto / Fixed, `Portion eaten` `All · ¾ · ½ · ¼` | `Segmented Controls` | `Picker` with `.segmented` |
| Graph range, on the period's title | `Menus` | `Menu` holding an inline `Picker` |
| Graph previous / next / `Now` | `Toolbars/iPhone/Top - Standard` buttons | `ToolbarItem` |
| Toggles (Graph metrics in options, target band, remote estimation) | `Toggles` | `Toggle` |
| Graph `Max` (8–25 mmol/L); serving amount on food rows | `Stepper` | `Stepper` |
| Food search (`All foods`) | `Toolbars/Search - Bottom`, `Text Fields` | `.searchable` |
| Number entry (glucose, insulin, carbohydrate, grams) | `Keyboard/iPhone/Key Pad` | `TextField` with the number pad and fixed-decimal formatting |
| Weight of a dictated food, in steps of 5 g ([voice 6.3](../../voice/requirements.md#6.3)) | `Pickers` (wheel) | `Picker` with `.wheel` |
| Back-dating, `Delete by Date…` | `Date and Time Pickers/Compact Picker` | `DatePicker` with `.compact` |
| Lists (Settings, About, change-food sheet, Graph options, Intake presets) | `Lists/Rows`, `Header`, `Footer`, `Rows with Swipe Actions` | `List`, `Section`, `.swipeActions` |
| Food rows (review, meal detail) | `Lists/Rows`, `Stepper`, `Rows with Swipe Actions` | `List` row: tap opens the change-food sheet; `Stepper`; swipe to `Remove` |
| Accessory signals (calibration, liquid, unknown region, degraded) | `Lists/Rows` (symbol + label) | `Label` rows in their own `Section` |
| Dose pill | `Buttons/Small/Glass Prominent`, tinted by tier | `.buttonStyle(.glassProminent)` with `.tint` |
| Graph metric toggles | `Buttons/Small/Glass` (off), `Glass Prominent` (on), neutral | toggle buttons marked with the series colour |
| Activity kind | `Menus` (pop-up) | `Picker` with `.menu` |
| Home quick entry (`Carbs`, `Insulin`, `Glucose`, `Activity`) | `Buttons/Large/Glass`, neutral | `Button` in a 2 × 2 grid |
| Home scheduled-dose card (`Log 15 U basal`, `Adjust`, dismiss, Insulin settings) | `Log`: `Buttons/Large/Glass Prominent`, accent-tinted, as it saves a record; `Adjust`: `Buttons/Large/Glass`; dismiss and Insulin settings: `Buttons/Regular/Glass`, icon only. None larger than a quick-entry button | `SaveButton`, `.buttonStyle(.wide)`, `.buttonStyle(.glass)` with `.labelStyle(.iconOnly)` |

## System surfaces

| Medata element | Kit component | Framework |
|---|---|---|
| Glucose widget | `System/Lock Screen Widgets` (Circular, Rectangular, Rectangular with Chart), `System/Home Screen/Widgets` (Small) | WidgetKit |
| Launchers (Capture, Log dose, Speak) | `System/Control Center` controls, `System/Home Screen Quick Actions` | App Intents, `ControlWidget` |
| Card of a record made through Siri (`Undo`, `Adjust`, `Save as quick-add`) | None: Siri draws the card around the app's view; its buttons are `Buttons/Regular/Bordered`, neutral | App Intents, `SnippetIntent` |
| Scheduled-dose reminder | `System/Notifications` | UserNotifications with actions |

## Text

The kit's text styles only; the role-to-style map is in `MASTER.md`. Big numbers (carb totals, current glucose) use Large Title.

## Custom elements

| Element | Built from | Reason |
|---|---|---|
| Camera preview and shutter | A RealityKit `RealityView` showing the capture's own `ARSession`; the shutter as [capture.md](pages/capture.md) gives it | The kit has no camera controls |
| Bubble level | Custom view: a ring and a bubble that moves in two axes ([capture.md](pages/capture.md)) | No kit equivalent |
| Small glucose widget's buttons | The emoji 🍔, 💉 and 📷, each on a capsule that is the whole tap target ([glucose-widget.md](pages/glucose-widget.md)) | User decision: at the widget's size the words were too small to read and the tap targets unclear |
| Telemetry and status capsules | `Label` with `.glassEffect()` | Assembled from system parts; the kit has no status capsule |
| Photo outlines and numbered badges | `Canvas` / `Path` | No kit equivalent |
| Estimating mark | The brand's three-stroke mark, animated ([platform 9.6](../requirements.md#9.6)) | Brand; every other wait uses the system spinner |
| Graph chart | Swift Charts | Apple framework; the kit has no charts |
| Records timeline list | `UICollectionView` list (plain) hosting SwiftUI rows | A SwiftUI `List` moves the visible rows when a record arrives above them ([records 9.5](../../records/requirements.md#9.5)); it looks and behaves as `Lists/Rows` |

## Shared elements

Elements that appear on more than one surface ([platform 9.7](../requirements.md#9.7)). Each is built once and looks and behaves the same on every surface listed.

| Element | Surfaces | Owner |
|---|---|---|
| Save button | Entry (every mode), Meal review (`Record 47 g`) | [platform](../) |
| Close button | The capture cover, the entry sheet | [platform](../) |
| Permission notice | Capture, Settings › Glucose, and any other surface whose feature needs a permission | [platform](../) |
| Estimating mark | Capture (estimating state) | [platform](../) |
| Number field | Entry (carbohydrate, insulin, glucose, activity), the gram editor on Meal review and Meal detail | [records](../../records/) |
| Dictation control | Entry (every mode of a new record), Note | [voice](../../voice/) |
| Name of a quick add | Meal review, Records | [voice](../../voice/) |
| Carbohydrate-amount form | Entry (carbohydrate), the preset editor | [records](../../records/) |
| Suggested dose | Meal review, Meal detail, Entry (carbohydrate), Entry (insulin) | [dosing](../../dosing/) |
| Glucose value in its status colour | Home, the glucose widgets, Records | [glucose](../../glucose/) |
| Total block | Meal review, Meal detail | [estimation](../../estimation/) |
| `corrected` marker | Meal review, Meal detail, Records | [estimation](../../estimation/) |
| Model tag | Capture (estimating state), Meal review, Meal detail, Records, Graph | [estimation](../../estimation/) |
| Photo with outlines and numbered badges | Meal review, Meal detail | [estimation](../../estimation/) |
| Food row | Meal review, Meal detail | [estimation](../../estimation/) |
| Accessory signal row | Meal review, Meal detail | [estimation](../../estimation/) |
