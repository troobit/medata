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
| [App icon](#app-icon) | `specs/platform/visual/brand/` | `Medata/Resources/AppIcon.icon/`, to be made |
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
| `seriesCarbs`, `seriesGlucose`, `seriesGlucoseBgl`, `seriesInsulinBolus`, `seriesInsulinBasal`, `areaInsulinBolus`, `areaInsulinBasal`, `seriesActivity`, `bandTarget`, `bandActivity` | The Graph, and the `series…` ones the symbols in Records. `seriesGlucose` is the sensor's line, its bubble and the Glucose button; `seriesGlucoseBgl`, for meter and typed readings, is a lighter tint written separately, so change both. Glucose is red by decision (platform Q8) |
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

The mark is three strokes, a bowl, a stem and a dot, in the accent colour on no background. Its master is `specs/platform/visual/brand/icon.svg`.

| Logo on the phone | Path | Status | What to change |
| --- | --- | --- | --- |
| Home Screen icon | `Medata/Resources/AppIcon.icon/` | to make | The SVG in its `Assets/` folder. See [App icon](#app-icon) |
| Estimating animation, shown while a meal is estimated | `Medata/Shared/Components/EstimatingMark.swift` | exists | The three paths, copied from `icon.svg`. The colour is `Color.medataAccent`, set in `Packages/MedataKit/Sources/Tokens/Tokens.swift` |
| The master of the mark | `specs/platform/visual/brand/icon.svg` | exists | The shape. Change it here first, then the icon and the animation above. Changing this file alone changes nothing on the phone |

No other screen shows the logo:

- About has no image.
- The launch screen is blank. `UILaunchScreen` in `Config/Medata-Info.plist` is an empty dictionary.
- The widgets use text and SF Symbols, in `MedataWidgets/GlucoseWidgetViews.swift`.
- Control Centre controls use SF Symbols, in `MedataWidgets/LauncherControls.swift`. The Home Screen quick actions name theirs in `UIApplicationShortcutItemIconSymbolName` in `Config/Medata-Info.plist`.
- Reminders attach no image, in `Packages/MedataKit/Sources/Dosing/Reminders.swift`.

These brand files do not change the phone. They are for the web and the README: `specs/platform/visual/brand/favicon-colour.svg`, `favicon-contrast.svg`, `favicon-default.svg` and `favicon.ico`. The root `README.md` shows `favicon-colour.svg`.

## App icon

The Home Screen shows the system's blank icon until two things are there: the icon's file, and the build setting that names it. With the file alone the build succeeds, says nothing, and the icon stays blank. The icon is made by eye in Icon Composer, which comes with Xcode and takes an SVG or a PNG as it is. It belongs here:

| Path | What it is |
| --- | --- |
| `Medata/Resources/AppIcon.icon/Assets/` | The images the icon is drawn from |
| `Medata/Resources/AppIcon.icon/icon.json` | The background, and each image's size and position. Icon Composer writes it |
| `Medata.xcodeproj/project.pbxproj` | The build setting that names the icon |

The brand's SVG files are in `specs/platform/visual/brand/`: `icon.svg`, the mark in green, and `favicon-colour.svg`, `favicon-contrast.svg` and `favicon-default.svg`.

### Set the icon

1. In Xcode, choose Xcode > Open Developer Tool > Icon Composer, and make a new icon.
2. Drag an SVG into it, or a PNG of 1024 × 1024. Set the background, size and position until it looks right. It needs no rounded corners, as the phone rounds them.
3. Save it as `AppIcon.icon` in `Medata/Resources/`. The project takes in everything under `Medata/`, so it needs adding nowhere else.
4. Name the icon in the project. Quit Xcode, then run this in Terminal, from the repository's folder. It adds the setting `ASSETCATALOG_COMPILER_APPICON_NAME`, for Debug and Release, and running it again changes nothing:

   ```sh
   sed -i '' 's/^[[:space:]]*ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;/ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon; &/' Medata.xcodeproj/project.pbxproj
   grep -c 'APPICON_NAME = AppIcon' Medata.xcodeproj/project.pbxproj    # prints 2
   ```

5. Run `make dev`, then check that the build has the icon:

   ```sh
   plutil -extract CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName raw .build/DerivedData/Build/Products/Debug-iphoneos/Medata.app/Info.plist    # prints AppIcon
   ```

6. Find Medata on the Home Screen.
7. Commit `Medata/Resources/AppIcon.icon/` and `Medata.xcodeproj/project.pbxproj` together: the setting without the file fails the build.

### Change it later

Open `Medata/Resources/AppIcon.icon` in Icon Composer, change it, save, and run `make dev`. To replace only the drawing, put the new image over the one in `Medata/Resources/AppIcon.icon/Assets/`, with the same file name.

### If it looks wrong

| What is seen | Why |
| --- | --- |
| The icon is blank, and the build succeeded | The build setting is missing: do step 4, then `make dev` |
| The drawing is a speck | The icon is a square of 1024 points, and an SVG is drawn at the `width` and `height` in its first tag. `icon.svg` says 512; the `favicon-*.svg` files say 32. Raise the size in Icon Composer, or those two numbers in the SVG |
| The build fails: an image `does not exist` | `icon.json` names an image that is not in `Assets/` |
| The build fails: no `app icon set, or icon stack named "AppIcon"` | The build setting and the file's name differ, or the file is not under `Medata/` |

The [estimating animation](#brand-mark) draws the logo in code and does not read the SVG. An icon does not touch the database, so on its own it erases no records. The icon carries no badge ([platform non-goals](../specs/platform/requirements.md#non-goals)).

## Defaults of settings

The default is the value a setting has until the user changes it. The owning spec states it. Pages are under `Medata/Pages/Settings/`, and modules under `Packages/MedataKit/Sources/`.

| Settings row | Spec | Page | Defaults set in |
| --- | --- | --- | --- |
| Glucose | [glucose](../specs/glucose/requirements.md) section 12 | `Glucose/` | `Glucose/GlucoseSettings.swift` in the modules |
| Capture | [estimation](../specs/estimation/requirements.md) section 13 | `Capture/` | The page; the order of methods in `Estimation/Volume/EstimateOrder.swift` in the modules |
| Insulin | [dosing](../specs/dosing/requirements.md) | `Insulin/` | `Dosing/InsulinSettings.swift` in the modules |
| Remote estimation | [estimation](../specs/estimation/requirements.md) section 13 | `RemoteEstimation/` | `RemoteEstimationStore.swift` beside the page; the models offered and the first one selected in `Medata/Resources/remote-models.json` |
| Food lookup | [lookup](../specs/lookup/requirements.md) section 4 | `FoodLookup/` | `FoodLookup/LookupSettings.swift` in the modules |
| Export | [records](../specs/records/requirements.md) section 12 | `ExportRow.swift` | |
| About | [platform](../specs/platform/requirements.md) section 8 | `About/` | |
| Developer | [platform](../specs/platform/requirements.md) section 4, [training](../specs/training/requirements.md) section 9, [estimation](../specs/estimation/requirements.md) section 13 | `Developer/` | The page, with the times `Model wait` offers; its 30 seconds with developer mode off, in `Estimation/Pipeline/ModelWait.swift` in the modules; developer mode itself, off, in `Platform/DeveloperMode.swift` in the modules |
| Estimation log, Benchmark | [training](../specs/training/requirements.md) sections 12 and 14 | `EstimationLog/`, `Benchmark/` | |

The rows and their order are in `SettingsPage.swift`. The Graph's defaults are under [Graph](#graph).
