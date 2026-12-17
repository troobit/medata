// Colour, spacing, motion and text-style tokens, mirroring specs/platform/visual/MASTER.md.
// A value a view needs that is not here is added to MASTER.md and then here, never written in the view.
import SwiftUI

// MARK: - Colour

public extension Color {
    /// Brand: only the control that saves a record, and the brand mark.
    static let medataAccent = Color(red: 0x63 / 255, green: 0xFF / 255, blue: 0x00 / 255)
    /// A label on the accent.
    static let onAccent = Color.black

    // Capture and photo surfaces (OLED)
    static let captureBackground = Color.black
    static let captureChromeText = Color.white
    /// Dims everything outside a selection.
    static let captureScrim = Color.black.opacity(0.45)

    /// σ < 0.20
    static let confidenceVeryLow = Color(white: 0.35)

    static let placeholderFG = Color.black
}

// The system colours come from UIKit, which macOS lacks; the package builds there for `swift test` and the Mac tools.
#if canImport(UIKit)
public extension Color {
    // Grouped surfaces. Adaptive; under the dark root they resolve to #000000 and #1C1C1E.
    static let surfacePrimary = Color(uiColor: .systemGroupedBackground)
    static let surfaceElevated = Color(uiColor: .secondarySystemGroupedBackground)
    static let textPrimary = Color(uiColor: .label)
    static let textSecondary = Color(uiColor: .secondaryLabel)
    static let separatorSubtle = Color(uiColor: .separator)

    // Indicators (never the accent)
    /// Level within tolerance, LiDAR available.
    static let indicatorGood = Color(uiColor: .systemGreen)
    static let indicatorWarn = Color(uiColor: .systemOrange)

    // Confidence tiers
    /// σ ≥ 0.75
    static let confidenceHigh = Color(uiColor: .systemGreen)
    /// 0.50 ≤ σ < 0.75
    static let confidenceModerate = Color(uiColor: .systemOrange)
    /// 0.20 ≤ σ < 0.50
    static let confidenceLow = Color(uiColor: .systemRed)

    /// Placeholder chip (stub meals).
    static let placeholderBG = Color(uiColor: .systemYellow)

    // Glucose status of a glucose value on Home, the widgets and Records rows (glucose 9.3, 9.4)
    static let glucoseLow = Color(uiColor: .systemRed)
    static let glucoseInRange = Color(uiColor: .systemGreen)
    static let glucoseHigh = Color(uiColor: .systemOrange)

    // Graph series
    static let seriesCarbs = Color(uiColor: .systemGreen)
    /// `cgm` readings.
    static let seriesGlucose = Color(uiColor: .systemRed)
    /// `bgl` readings: a lighter red.
    static let seriesGlucoseBgl = Color(uiColor: .systemRed).mix(with: .white, by: 0.45)
    /// The 3.9–10.0 mmol/L target band.
    static let bandTarget = Color(uiColor: .systemGreen).opacity(0.10)
    static let seriesInsulinBolus = Color(uiColor: .systemTeal)
    static let seriesInsulinBasal = Color(uiColor: .systemPurple)
    static let seriesActivity = Color(uiColor: .systemPink)
    /// The shaded active period: a ground, not a mark.
    static let bandActivity = seriesActivity.opacity(0.13)
}
#endif

// MARK: - Spacing

/// The 4 / 8 / 16 / 24 / 32 / 48 pt scale.
public enum Spacing {
    public static let xxSmall: CGFloat = 4
    public static let xSmall: CGFloat = 8
    public static let small: CGFloat = 16
    public static let medium: CGFloat = 24
    public static let large: CGFloat = 32
    public static let xLarge: CGFloat = 48
}

// MARK: - Motion

/// The motion table. Rows the system animates itself (capture-path change, glass morphs) have no token.
public enum Motion {
    /// Press feedback on a button or row: 100 ms.
    public static let press = Animation.snappy(duration: 0.1)
    /// Shutter pulse: 150 ms.
    public static let shutterPulse = Animation.snappy(duration: 0.15)
    /// Review and detail present: 280 ms.
    public static let presentEnter = Animation.smooth(duration: 0.28)
    /// Review and detail dismiss: 180 ms.
    public static let presentExit = Animation.smooth(duration: 0.18)
}

// MARK: - Text styles

/// The kit's text styles by the role each is used for. No custom sizes.
public extension Font {
    /// Carb totals; current glucose on Home.
    static let total = Font.largeTitle.bold().monospacedDigit()
    /// The `g carbs` suffix beside a total.
    static let totalSuffix = Font.title3
    /// Food names; row values.
    static let rowValue = Font.headline
    /// Body copy.
    static let copy = Font.body
    /// The mass line; secondary values.
    static let secondaryValue = Font.subheadline
    /// Capture metadata; timestamps.
    static let metadata = Font.footnote
    /// The model tag; telemetry and status capsules; badges.
    static let tag = Font.caption
    /// Digits in the photo's numbered badges.
    static let badgeDigit = Font.caption2
}
