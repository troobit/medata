# Medata — Design System (Master)

**Platform:** the latest iOS release (iOS 27 on 2026-12-03), SwiftUI, iPhone only. Capture and the Graph are designed for portrait and landscape; every other screen follows the device orientation with standard layouts.
**Brief:** Content first. The camera feed, the food photo and the numbers are the point; chrome floats over them in Liquid Glass and stays out of the way.

**Components:** every UI element starts from Apple's [iOS 27 UI Kit](https://www.sketch.com/s/04c24d8b-38fb-4afb-8836-36617e022f02/components); `components.md` maps each element to its kit component and lists the custom ones with their reasons ([platform 9.3](../requirements.md#9.3)).

Read this file first for any view, then `components.md`, then `pages/<screen>.md`. These files are the starting point, not a limit. The kit and the tokens are what a screen is built from by default; a builder MAY depart from them where the result is better for the user — a custom element, a new token, a new interaction — and records the departure here: a custom element in `components.md` with its reason, a new or changed token in this file, never a value written in a view. A page holds the copy and state lists its requirements point to, and any layout the user has fixed for that screen, under its own Layout heading. Other layout — position, size, grouping and order of elements on a screen — is the builder's choice. Where any of these files disagrees with a requirement, the requirement wins.

---

## Style

| Layer | Used on | Treatment |
|---|---|---|
| **Liquid Glass** | All floating chrome and controls — close buttons, the capture top bar, path control, telemetry and status capsules, toolbars, the tab bar, sheets — over the camera preview and photos included | The system material only: `glassEffect`, the `.glass` / `.glassProminent` button styles, and standard controls that adopt it. Elements that appear together share a `GlassEffectContainer` so they blend and morph. |
| **Dark (OLED)** | App-wide; one root declaration renders the whole app dark | Pure black `#000000` base; grouped surfaces black with `#1C1C1E` elevated cards. |
| **Minimalism** | Carb totals, row figures | Large Title numerals, generous negative space. |
| **One accent** | The control that saves a record, and the brand mark | `#63FF00`. Nothing else uses it: other controls are neutral glass, and the app's global tint is not the accent. |
| **Touch-first** | Every control | Press feedback within 100 ms, solid colours over gradients. |

---

## Colour tokens

```swift
extension Color {
    // Brand: only the control that saves a record, and the brand mark
    static let medataAccent       = Color(red: 0x63/255, green: 0xFF/255, blue: 0x00/255) // #63FF00

    // Capture and photo surfaces (OLED)
    static let captureBackground  = Color.black
    static let captureChromeText  = Color.white
    static let captureScrim       = Color.black.opacity(0.45)   // dims everything outside a selection

    // Grouped surfaces. Adaptive, so a light theme stays a small revert;
    // under the dark root they resolve to #000000 and #1C1C1E.
    static let surfacePrimary     = Color(uiColor: .systemGroupedBackground)
    static let surfaceElevated    = Color(uiColor: .secondarySystemGroupedBackground)
    static let textPrimary        = Color(uiColor: .label)
    static let textSecondary      = Color(uiColor: .secondaryLabel)
    static let separatorSubtle    = Color(uiColor: .separator)

    // Indicators (system colours; never the accent)
    static let indicatorGood      = Color(uiColor: .systemGreen)  // level within tolerance, LiDAR available
    static let indicatorWarn      = Color(uiColor: .systemOrange)

    // Confidence tiers
    static let confidenceHigh     = Color(uiColor: .systemGreen)  // σ ≥ 0.75
    static let confidenceModerate = Color(uiColor: .systemOrange) // 0.50 ≤ σ < 0.75
    static let confidenceLow      = Color(uiColor: .systemRed)    // 0.20 ≤ σ < 0.50
    static let confidenceVeryLow  = Color(white: 0.35)            // σ < 0.20

    // Placeholder chip (stub meals)
    static let placeholderBG      = Color(uiColor: .systemYellow)
    static let placeholderFG      = Color.black

    // Glucose status of a glucose value on Home, the widgets and Records rows (glucose 9.3, 9.4)
    static let glucoseLow         = Color(uiColor: .systemRed)    // below the target range
    static let glucoseInRange     = Color(uiColor: .systemGreen)  // within it
    static let glucoseHigh        = Color(uiColor: .systemOrange) // above it

    // Graph series
    static let seriesCarbs        = Color(uiColor: .systemGreen)
    static let seriesGlucose      = Color(uiColor: .systemRed)    // cgm readings
    static let seriesGlucoseBgl   = Color(uiColor: .systemRed).mix(with: .white, by: 0.45) // bgl readings: a lighter red
    static let bandTarget         = Color(uiColor: .systemGreen).opacity(0.10) // 3.9–10.0 mmol/L target band
    static let seriesInsulinBolus = Color(uiColor: .systemTeal)   // distinct from glucose, carbs and basal
    static let seriesInsulinBasal = Color(uiColor: .systemPurple)
    static let areaInsulinBolus   = seriesInsulinBolus.opacity(0.25) // insulin on board: deeper where doses overlap
    static let areaInsulinBasal   = seriesInsulinBasal.opacity(0.25)
    static let seriesActivity     = Color(uiColor: .systemPink)
    static let bandActivity       = seriesActivity.opacity(0.13)  // shaded active period: a ground, not a mark
}
```

Chrome over the camera and photos has no colour token: it is system Liquid Glass with `captureChromeText`.

Confidence pills carry icon plus text, never colour alone.

---

## Text styles

The kit's text styles only; no custom sizes.

| Kit text style | Used for |
|---|---|
| Large Title, bold, monospaced digits | Carb totals (review, meal detail); current glucose on Home |
| Title 3 | The `g carbs` suffix beside a Large Title total |
| Headline | Food names; row values |
| Body | Body copy |
| Subheadline | The mass line; secondary values |
| Footnote | Capture metadata; timestamps |
| Caption 1 | The model tag; telemetry and status capsules; badges |
| Caption 2 | Digits in the photo's numbered badges |

Numbers use `.monospacedDigit()` so values don't shift as they animate.

---

## Spacing

4 / 8 / 16 / 24 / 32 / 48 pt scale. No arbitrary values. Whitespace is the design.

---

## Motion

| Trigger | Duration | Easing |
|---|---|---|
| Press feedback (button, row) | 100 ms | spring `.snappy(duration: 0.1)` |
| Capture-path change | system | the segmented control's own animation |
| Shutter pulse | 150 ms | spring `.snappy` |
| Review and detail present | 280 ms enter / 180 ms exit | spring `.smooth` |
| Glass elements appearing or changing shape | system | morph within a `GlassEffectContainer` |

Animate `transform` and `opacity` only, never `width`, `height`, `top` or `left`.

---

## Layout primitives

- **Shell:** the system tab bar — Home, Graph, Records, Settings — with Capture as the kit's prominent tab. Capture opens full-screen with the bar hidden and a `Close` control. Records and the Graph push the meal detail in their own navigation stacks. Intake, carbohydrate, insulin, glucose and activity entry are sheets ([platform 6.1](../requirements.md#6.1), [6.3](../requirements.md#6.3), [6.4](../requirements.md#6.4)).
- **Safe area:** the camera preview is full-bleed; every control respects the safe areas in portrait and landscape.

---

## Anti-patterns

- Custom blurs or frosted fills that imitate glass — use the system material.
- A custom control that does no more for the user than the kit's own (`components.md`).
- The accent on anything but the control that saves a record and the brand mark; the app's global tint set to the accent.
- Emojis as icons (SF Symbols only), except the small glucose widget's buttons (`components.md`).
- Animating layout properties.
- The placeholder chip as a full-width banner — it is a small pill below the carb total.

---

## Pre-delivery checklist (every screen)

- [ ] Every element from the kit, or a custom element listed with its reason (`components.md`)
- [ ] SF Symbols only, except where `components.md` lists an emoji
- [ ] Press feedback within 100 ms
- [ ] Safe areas respected (notch, Dynamic Island, home indicator), in landscape too for Capture and the Graph
- [ ] One primary action; the accent only on the control that saves
