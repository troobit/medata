# Components

Every UI element and the [Apple iOS 27 UI Kit](https://www.sketch.com/s/04c24d8b-38fb-4afb-8836-36617e022f02/components) component it is built from ([platform 9.3](../requirements.md#9.3)). Kit paths are the kit's own symbol paths, Dark variants. When the app moves to a new iOS release, this map moves to that release's kit.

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
| Loading, except while estimating | `Progress Indicators` (Indeterminate Spinner) | `ProgressView` |
| Scroll edges | `Scroll Edge Effect` | system default |

## Controls

| Medata element | Kit component | SwiftUI |
|---|---|---|
| Primary action (`Record 47 g`) | `Buttons/Large/Glass Prominent`, accent-tinted | `.buttonStyle(.glassProminent)` |
| Secondary actions (`2-view`, `Retake`, `Keep as-is`, `Retry`) | `Buttons/Regular/Glass` or `Glass Prominent`, neutral | `.buttonStyle(.glass)` / `.glassProminent` |
| Destructive actions (`Delete`, `Remove`) | `Buttons/…/Destructive`, `Lists/Buttons` (Destructive) | `Button(role: .destructive)` |
| Capture path `1-VIEW` / `2-VIEW` | `Segmented Controls/Glass` | `Picker` with `.segmented` |
| `Torch` on the capture screen | `Buttons/Regular/Glass` as a toggle | `Toggle` with `.button` style |
| `Photos` on the capture screen | `Buttons/Regular/Glass`, opening the system photo picker | `PhotosPicker` with `.buttonStyle(.glass)` |
| Graph range, scale Auto / Fixed, whole-meal scale `All · ¾ · ½ · ¼` | `Segmented Controls` | `Picker` with `.segmented` |
| Graph previous / next / `Today` | `Toolbars/iPhone/Top - Standard` buttons | `ToolbarItem` |
| Toggles (Graph metrics in options, target band, remote estimation) | `Toggles` | `Toggle` |
| Graph `Max` (8–25 mmol/L); serving amount on food rows | `Stepper` | `Stepper` |
| Food search (`All foods`) | `Toolbars/Search - Bottom`, `Text Fields` | `.searchable` |
| Number entry (glucose, insulin, carbohydrate, grams) | `Keyboard/iPhone/Key Pad` | `TextField` with the number pad and fixed-decimal formatting |
| Back-dating, `Delete by Date…` | `Date and Time Pickers/Compact Picker` | `DatePicker` with `.compact` |
| Lists (Records, Settings, About, change-food sheet, Graph options, Intake presets) | `Lists/Rows`, `Header`, `Footer`, `Rows with Swipe Actions` | `List`, `Section`, `.swipeActions` |
| Food rows (review, meal detail) | `Lists/Rows`, `Stepper`, `Rows with Swipe Actions` | `List` row: tap opens the change-food sheet; `Stepper`; swipe to `Remove` |
| Accessory signals (calibration, liquid, unknown region, degraded) | `Lists/Rows` (symbol + label) | `Label` rows in their own `Section` |
| Confidence and dose pill | `Buttons/Small/Glass Prominent`, tinted by tier | `.buttonStyle(.glassProminent)` with `.tint` |
| Graph metric toggles | `Buttons/Small/Glass` (off), `Glass Prominent` (on), neutral | toggle buttons marked with the series colour |
| Activity kind | `Menus` (pop-up) | `Picker` with `.menu` |
| Macro placeholders (`Protein`, `Fat` — `soon`) | `Lists/Rows`, disabled | disabled `LabeledContent` rows |
| Home quick entry (Intake, Dose, BSL, Activity) | `Buttons/Large/Glass`, neutral | `Button` in a 2 × 2 grid |

## System surfaces

| Medata element | Kit component | Framework |
|---|---|---|
| Glucose widget | `System/Lock Screen Widgets` (Circular, Rectangular, Rectangular with Chart), `System/Home Screen/Widgets` (Small) | WidgetKit |
| Launchers (Capture, Log dose, Log glucose) | `System/Control Center` controls, `System/Home Screen Quick Actions` | App Intents, `ControlWidget` |
| Scheduled-dose reminder | `System/Notifications` | UserNotifications with actions |

## Text

The kit's text styles only; the role-to-style map is in `MASTER.md`. Big numbers (carb totals, current glucose) use Large Title.

## Custom elements (approved; no kit equivalent)

| Element | Built from | Reason |
|---|---|---|
| Camera preview and shutter | ARKit view; a 76 pt custom button | The kit has no camera controls |
| Bubble level | Custom view | No kit equivalent |
| Telemetry and status capsules | `Label` with `.glassEffect()` | Assembled from system parts; the kit has no status capsule |
| Photo outlines and numbered badges | `Canvas` / `Path` | No kit equivalent |
| Estimating mark | The brand's three-stroke mark, animated ([platform 9.6](../requirements.md#9.6)) | Brand; every other wait uses the system spinner |
| Graph chart | Swift Charts | Apple framework; the kit has no charts |

## Shared elements

Elements that appear on more than one surface ([platform 9.7](../requirements.md#9.7)). Each is built once and looks and behaves the same on every surface listed.

| Element | Surfaces | Owner |
|---|---|---|
| Save button | Entry (every mode), Meal review (`Record 47 g`) | [platform](../) |
| Permission notice | Capture, Settings › Glucose, and any other surface whose feature needs a permission | [platform](../) |
| Estimating mark | Capture (estimating state) | [platform](../) |
| Number field | Entry (carbohydrate, insulin, glucose, activity), the gram editor on Meal review and Meal detail | [records](../../records/) |
| Carbohydrate-amount form | Entry (carbohydrate), the preset editor | [records](../../records/) |
| Dose readout | Meal review, Meal detail, Entry (carbohydrate) | [dosing](../../dosing/) |
| Total block | Meal review, Meal detail | [estimation](../../estimation/) |
| `corrected` marker | Meal review, Meal detail, Records | [estimation](../../estimation/) |
| Model tag | Capture (estimating state), Meal review, Meal detail, Records, Graph | [estimation](../../estimation/) |
| Confidence pill | Meal review, Meal detail | [estimation](../../estimation/) |
| Photo with outlines and numbered badges | Meal review, Meal detail | [estimation](../../estimation/) |
| Food row | Meal review, Meal detail | [estimation](../../estimation/) |
| Accessory signal row | Meal review, Meal detail | [estimation](../../estimation/) |
