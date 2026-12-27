// Tokens: colour, spacing, motion and text-style tokens, mirroring specs/platform/visual/MASTER.md. Depends on nothing.
//
// This module is the one place a colour is written; the lint rule `colour_outside_tokens` fails
// one anywhere else (platform 9.1, 9.2). A new or changed token goes into MASTER.md as well.

import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// MARK: - Colour

extension Color {
    // Brand: only the control that saves a record, and the brand mark
    public static let medataAccent = Color(red: 0x63 / 255, green: 0xFF / 255, blue: 0x00 / 255) // #63FF00

    // Capture and photo surfaces (OLED)
    public static let captureBackground = Color.black
    public static let captureChromeText = Color.white
    public static let captureScrim = Color.black.opacity(0.45) // dims everything outside a selection

    // Confidence tier below 0.20
    public static let confidenceVeryLow = Color(white: 0.35)

    // Placeholder chip (stub meals), text
    public static let placeholderFG = Color.black
}

// The tokens below are built on UIKit's system colours, which macOS lacks; the package also builds
// for macOS so the Mac tools can link it.
#if canImport(UIKit)
extension Color {
    // Grouped surfaces. Adaptive, so a light theme stays a small revert;
    // under the dark root they resolve to #000000 and #1C1C1E.
    public static let surfacePrimary = Color(uiColor: .systemGroupedBackground)
    public static let surfaceElevated = Color(uiColor: .secondarySystemGroupedBackground)
    public static let textPrimary = Color(uiColor: .label)
    public static let textSecondary = Color(uiColor: .secondaryLabel)
    public static let separatorSubtle = Color(uiColor: .separator)

    // Indicators (system colours; never the accent)
    public static let indicatorGood = Color(uiColor: .systemGreen) // level within tolerance, LiDAR available
    public static let indicatorWarn = Color(uiColor: .systemOrange)

    // Confidence tiers
    public static let confidenceHigh = Color(uiColor: .systemGreen) // σ ≥ 0.75
    public static let confidenceModerate = Color(uiColor: .systemOrange) // 0.50 ≤ σ < 0.75
    public static let confidenceLow = Color(uiColor: .systemRed) // 0.20 ≤ σ < 0.50

    // Placeholder chip (stub meals), background
    public static let placeholderBG = Color(uiColor: .systemYellow)

    // Glucose status of a glucose value on Home, the widgets and Records rows (glucose 9.3, 9.4)
    public static let glucoseLow = Color(uiColor: .systemRed) // below the target range
    public static let glucoseInRange = Color(uiColor: .systemGreen) // within it
    public static let glucoseHigh = Color(uiColor: .systemOrange) // above it

    // Graph series
    public static let seriesCarbs = Color(uiColor: .systemGreen)
    public static let seriesGlucose = Color(uiColor: .systemRed) // cgm readings
    public static let seriesGlucoseBgl = Color(uiColor: .systemRed).mix(with: .white, by: 0.45) // bgl readings: a lighter red
    public static let bandTarget = Color(uiColor: .systemGreen).opacity(0.10) // 3.9–10.0 mmol/L target band
    public static let seriesInsulinBolus = Color(uiColor: .systemTeal) // distinct from glucose, carbs and basal
    public static let seriesInsulinBasal = Color(uiColor: .systemPurple)
    public static let areaInsulinBolus = seriesInsulinBolus.opacity(0.25) // insulin on board: deeper where doses overlap
    public static let areaInsulinBasal = seriesInsulinBasal.opacity(0.25)
    public static let seriesActivity = Color(uiColor: .systemPink)
    public static let bandActivity = seriesActivity.opacity(0.13) // shaded active period: a ground, not a mark
}
#endif

// MARK: - Text styles

/// The kit's text styles by role; no custom sizes.
extension Font {
    /// Carb totals (review, meal detail); current glucose on Home.
    public static let largeNumber = Font.largeTitle.bold().monospacedDigit()
    /// The `g carbs` suffix beside a large-number total.
    public static let largeNumberUnit = Font.title3
    /// Food names; row values.
    public static let row = Font.headline
    /// Body copy.
    public static let bodyCopy = Font.body
    /// The mass line; secondary values.
    public static let secondaryValue = Font.subheadline
    /// Capture metadata; timestamps.
    public static let metadata = Font.footnote
    /// The model tag; telemetry and status capsules; badges.
    public static let tag = Font.caption
    /// Digits in the photo's numbered badges.
    public static let badgeDigit = Font.caption2
}

// MARK: - Spacing

/// The spacing scale, in points. No other spacing value is used.
public enum Spacing {
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 8
    public static let m: CGFloat = 16
    public static let l: CGFloat = 24
    public static let xl: CGFloat = 32
    public static let xxl: CGFloat = 48
}

// MARK: - Motion

/// The motion table. Rows MASTER.md marks `system` (capture-path change, glass morphing) use the
/// control's own animation and have no token. Animate transform and opacity only.
public enum Motion {
    /// Press feedback on a button or row: 100 ms.
    public static let press = Animation.snappy(duration: 0.1)
    /// The shutter pulse: 150 ms.
    public static let shutterPulse = Animation.snappy(duration: 0.15)
    /// Review and detail appearing: 280 ms.
    public static let presentEnter = Animation.smooth(duration: 0.28)
    /// Review and detail leaving: 180 ms.
    public static let presentExit = Animation.smooth(duration: 0.18)
}
