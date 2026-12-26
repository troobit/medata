# The interface's defaults: where they are and how to change them

Find what you want to change in the table, and follow it to the file. Each thing on screen is decided in a spec, a document under `specs/` that says what the app must do, and built in a source file. Change the spec first, then the code, so the two agree. For someone new to Swift, [SWIFT_PRIMER.md](SWIFT_PRIMER.md#one-change-by-hand) takes one change of wording through every step.

Colours, sizes and spacing are **tokens**: named values such as `Color.glucoseLow`, defined once and used by name, so one edit changes every screen ([platform 9.1](../specs/platform/requirements.md#9.1)).

| What | Decided in | Built in |
| --- | --- | --- |
| [Text](#text) | `specs/platform/visual/pages/<page>.md`, and the owning spec's requirements | `Medata/Pages/<Page>/` |
| [Colours](#colours) | `specs/platform/visual/MASTER.md`, Colour tokens | `Packages/MedataKit/Sources/Tokens/Tokens.swift` |
| [Type, spacing, motion](#type-spacing-and-motion) | `specs/platform/visual/MASTER.md` | `Tokens.swift` |
| [Controls and symbols](#controls-and-symbols) | `specs/platform/visual/components.md` | `Medata/Shared/Components/`, and each page |
| [Graph](#graph) | `specs/records/requirements.md` section 11, `specs/platform/visual/pages/trends.md` | `Medata/Pages/Graph/` |
| [Widgets](#widgets) | `specs/glucose/requirements.md` section 11, `specs/platform/visual/pages/glucose-widget.md` | `MedataWidgets/` |
| [App name](#app-name) | | `Config/Medata-Info.plist`, `Config/MedataWidgets-Info.plist` |
| [Brand mark](#brand-mark) | `specs/platform/visual/brand/` | `Medata/Shared/Components/EstimatingMark.swift` |
| [App icon](#app-icon) | `specs/platform/visual/brand/icon.svg` | not in the app |
| [Defaults of settings](#defaults-of-settings) | The owning spec's requirements | The file that holds each setting |

After a change: `make lint` and the tests of what you touched ([QUICKSTART.md](QUICKSTART.md#run-the-tests)). To look at the result, run the app in a simulator, with records in it if the screen needs some ([how](SWIFT_PRIMER.md#8-look-at-it)).

## Text

- There is no strings file. Each string is written where it is shown, in the page's folder under `Medata/Pages/`, named as the user sees the page (`Home`, `Graph`, `Records`, `Capture`, `MealDetail`, `Entry`, `Settings/<row>`).
- To find a string, search for it: `grep -rn "No records" Medata MedataWidgets Packages/MedataKit/Sources`. Text made from values (`Record 47 g`, `1-VIEW · depth · 25 Aug 2026, 14:32`) is built in `Medata/Shared/Formatters/` or beside the view; search for its fixed part.
- The exact copy and the states of a screen are in its page file, `specs/platform/visual/pages/`: `home.md`, `capture.md`, `capture-error.md`, `meal-review.md`, `result.md`, `records.md`, `trends.md` (the Graph), `glucose-settings.md`, `glucose-widget.md`, `about.md`.
- The UI tests find elements by identifier, and some by their text. After changing a string, search `MedataUITests/` for the old one.
- Permission prompts are in `Config/Medata-Info.plist` (`NS…UsageDescription`). Each ends with a full stop and has no apostrophe and no `//`, which the plist's preprocessing breaks on.
- Tab titles and their symbols are in `Medata/App/RootTabs.swift`. The Home Screen quick actions are `UIApplicationShortcutItems` in `Config/Medata-Info.plist`; the Siri and Shortcuts phrases are in `Medata/App/MedataShortcuts.swift`.
- Language is Irish/British English and dates are `en_IE` ([product rule 8](../specs/README.md#product-rules)).

## Colours

- Every colour is a token in `Packages/MedataKit/Sources/Tokens/Tokens.swift`, mirroring the Colour tokens block of `specs/platform/visual/MASTER.md`. Change both together.
- A view uses a token by name (`Color.glucoseLow`, `Color.seriesCarbs`). A colour written anywhere else fails `make lint` (the `colour_outside_tokens` rule in `.swiftlint.yml`).
- The accent `#63FF00` is `Color.medataAccent`. It is used by `SaveButton` and the brand mark and nowhere else ([platform 9.5](../specs/platform/requirements.md#9.5)).
- The app's tint is not the accent. It is the white `AccentColor` in `Medata/Resources/Assets.xcassets/AccentColor.colorset/Contents.json`.
- The app is dark throughout: `.preferredColorScheme(.dark)` in `Medata/App/MedataApp.swift`.

| Tokens | Colour |
| --- | --- |
| `glucoseLow`, `glucoseInRange`, `glucoseHigh` | A glucose value below, within and above the target range |
| `seriesCarbs`, `seriesGlucose`, `seriesGlucoseBgl`, `seriesInsulinBolus`, `seriesInsulinBasal`, `seriesActivity`, `bandTarget`, `bandActivity` | The Graph, and the `series…` ones the symbols in Records. `seriesGlucose` is the sensor's line, its bubble and the Glucose button; `seriesGlucoseBgl`, for meter and typed readings, is a lighter tint written separately, so change both. Glucose is red by decision (platform Q8) |
| `confidenceHigh`, `confidenceModerate`, `confidenceLow`, `confidenceVeryLow` | The confidence pill |
| `captureBackground`, `captureChromeText`, `captureScrim` | The capture screen and photos |
| `surfacePrimary`, `surfaceElevated`, `textPrimary`, `textSecondary`, `separatorSubtle` | Lists and cards |
| `indicatorGood`, `indicatorWarn` | The level and depth indicators on capture |
| `placeholderFG`, `placeholderBG` | The chip on a meal made with stub models |

## Type, spacing and motion

In `Tokens.swift`, under `Text styles`, `Spacing` and `Motion`, mirroring the same headings in `MASTER.md`.

- Type: `Font.largeNumber`, `largeNumberUnit`, `row`, `bodyCopy`, `secondaryValue`, `metadata`, `tag`, `badgeDigit`. Each is one of the system's text styles. The one custom size is the widget's emoji, scaled to its button.
- Spacing: `Spacing.xs` to `Spacing.xxl`, 4 / 8 / 16 / 24 / 32 / 48 pt.
- One gap on one page is changed where it is used, by naming another token: `VStack(spacing: Spacing.s)`. `visual/pages/<page>.md` has to change only where its Layout table gives that size; the rest is the builder's choice.
- Motion: `Motion.press`, `shutterPulse`, `presentEnter`, `presentExit`.

## Controls and symbols

- `specs/platform/visual/components.md` maps every element to the system component it is built from, and lists each custom element with its reason. A new custom element is added there.
- Shared elements are in `Medata/Shared/Components/` (`SaveButton`, `CloseButton`, `WideButtonStyle`, `PermissionNotice`, `RecordRow`, `FoodRow`, `TotalBlock`, `GlucoseValueText`, `DosePill`). How they behave is in [agent-notes/platform-design-system.md](agent-notes/platform-design-system.md).
- Icons are SF Symbols, named where they are used (`systemImage: "house"`). The one exception is the small glucose widget's emoji buttons.

## Graph

| What | Where |
| --- | --- |
| What is drawn, the axes, the marks, the latest-reading bubble | `Medata/Pages/Graph/GraphChart.swift` |
| The page, its range control and toolbar | `Medata/Pages/Graph/GraphPage.swift` |
| Which series are on at first, and the glucose axis (automatic, or fixed from 8 to 25 mmol/L) | `Medata/Pages/Graph/GraphOptions/GraphOptions.swift` |
| How readings and events become series, and the automatic axis | `Packages/MedataKit/Sources/Records/Graph.swift` |
| Day, week and month, and the Monday week | `Packages/MedataKit/Sources/Records/Period.swift` |
| Colours of the series and bands | The `series…` and `band…` tokens |
| The target band's range | The user's target range, in Glucose settings |

The reasons behind the chart's layout are in [agent-notes/records-graph.md](agent-notes/records-graph.md).

## Widgets

- Layouts and text: `MedataWidgets/GlucoseWidgetViews.swift`. The names shown in the widget gallery (`Glucose`, `Glucose chart`): `MedataWidgets/GlucoseWidgets.swift`.
- Control Centre and Lock Screen controls: `MedataWidgets/LauncherControls.swift`.
- Widgets use the same tokens as the app.

## App name

`CFBundleDisplayName` in `Config/Medata-Info.plist` (the name under the icon) and in `Config/MedataWidgets-Info.plist`. Both are `Medata`.

## Brand mark

- `specs/platform/visual/brand/icon.svg` is the mark: three strokes (bowl, stem, dot) in the accent on no background, in a 128-unit square.
- `favicon-colour.svg`, `favicon-contrast.svg`, `favicon-default.svg` and `favicon.ico` are the mark for the web and the README; the root `README.md` shows `favicon-colour.svg`.
- In the app the mark is drawn in code, not loaded from the file: `Medata/Shared/Components/EstimatingMark.swift` holds the same three paths and animates them while an estimate is made. A change to the mark's shape is made in both.

## App icon

The app has no icon, so the Home Screen shows the system's blank one. `Medata/Resources/Assets.xcassets`, the asset catalogue Xcode builds images and colours from, holds `AccentColor` alone, and the project names no icon. No spec asks for one.

To add one:

1. Make a 1024 × 1024 PNG with no transparency. This draws the brand mark on black, centred and filling 81 % of the width:

   ```sh
   inkscape specs/platform/visual/brand/icon.svg --export-type=png --export-width=1024 \
     --export-background='#000000' --export-background-opacity=1 \
     --export-png-color-mode=RGB_8 -o AppIcon.png
   ```

   For a wider margin add `--export-area=-64:-64:576:576`, with which the mark fills 65 %. `sips -g pixelWidth -g pixelHeight -g hasAlpha AppIcon.png` should print 1024, 1024 and `no`.

2. Make the folder `Medata/Resources/Assets.xcassets/AppIcon.appiconset/`. Move `AppIcon.png` into it and put this beside it as `Contents.json`:

   ```json
   {
     "images" : [
       { "filename" : "AppIcon.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" }
     ],
     "info" : { "author" : "xcode", "version" : 1 }
   }
   ```

   Xcode makes the other sizes, and the phone rounds the corners. The files need no entry in the project, which takes in everything under `Medata/`.

3. Name the icon in `Medata.xcodeproj/project.pbxproj`. The app target has two build configurations, Debug and Release, and each has a line `ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;`. Add this above both:

   ```text
   ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
   ```

   In Xcode it is the App Icon field in the target's General tab.

4. Build, run, and go to the simulator's Home Screen (Shift-Command-H).

To change the icon later, replace `AppIcon.png`.

A layered icon with the system's glass, dark and tinted appearances is made in Icon Composer (`/Applications/Xcode.app/Contents/Applications/Icon Composer.app`), which saves an `AppIcon.icon` file. It goes in `Medata/Resources/` and is named by the same build setting. This has not been tried in this project.

The icon carries no badge ([platform non-goals](../specs/platform/requirements.md#non-goals)).

## Defaults of settings

The default is the value a setting has until the user changes it. The owning spec states it. Pages are under `Medata/Pages/Settings/`, and modules under `Packages/MedataKit/Sources/`.

| Settings row | Spec | Page | Defaults set in |
| --- | --- | --- | --- |
| Glucose | [glucose](../specs/glucose/requirements.md) section 12 | `Glucose/` | `Glucose/GlucoseSettings.swift` in the modules |
| Capture | [estimation](../specs/estimation/requirements.md) section 13 | `Capture/` | The page; the order of methods in `Estimation/Volume/EstimateOrder.swift` in the modules |
| Insulin | [dosing](../specs/dosing/requirements.md) | `Insulin/` | `Dosing/InsulinSettings.swift` in the modules |
| Remote estimation | [estimation](../specs/estimation/requirements.md) section 13 | `RemoteEstimation/` | `RemoteEstimationStore.swift` beside the page; the models offered and the first one selected in `Medata/Resources/remote-models.json` |
| Export | [records](../specs/records/requirements.md) section 12 | `ExportRow.swift` | |
| About | [platform](../specs/platform/requirements.md) section 8 | `About/` | |
| Developer | [platform](../specs/platform/requirements.md) section 4, [training](../specs/training/requirements.md) section 9 | `Developer/` | The page; developer mode itself, off, in `Platform/DeveloperMode.swift` in the modules |
| Estimation log, Benchmark | [training](../specs/training/requirements.md) sections 12 and 14 | `EstimationLog/`, `Benchmark/` | |

The rows and their order are in `SettingsPage.swift`. The Graph's defaults are under [Graph](#graph).
