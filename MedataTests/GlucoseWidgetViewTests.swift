import Foundation
import Navigation
import SwiftUI
import Testing
import Tokens
import UIKit
import WidgetKit
import WidgetShared

/// The four widget layouts (glucose 9.4, 9.5, 11.1, 11.3, 11.6, 11.7). What a layout carries is
/// read from `GlucoseLayout`; what it draws is read from the pixels of the rendered view.
@MainActor
struct GlucoseWidgetViewTests {
    private let target = TargetRange(lower: 3.9, upper: 10.0)
    private static let modes: [WidgetRenderingMode] = [.fullColor, .accented, .vibrant]

    private func entry(_ mmol: Double?, trend: Trend? = nil) -> GlucoseEntry {
        let now = Date.now
        guard let mmol else { return GlucoseEntry(date: now, display: GlucoseDisplay(nil, target: target), chart: []) }
        let point = GlucosePoint(time: now - 300, mmol: mmol, provenance: .cgm, seq: 1)
        let line = (0..<36).map { GlucosePoint(time: now - Double($0) * 300, mmol: 5 + Double($0 % 6) / 2, provenance: .cgm, seq: nil) }
        return GlucoseEntry(date: now, display: GlucoseDisplay(CurrentGlucose(point: point, trend: trend), target: target), chart: line.reversed())
    }

    // MARK: What each layout carries

    @Test func theFamiliesGiveTheFourLayouts() {
        #expect(GlucoseLayout(family: .accessoryCircular, chart: false) == .circular)
        #expect(GlucoseLayout(family: .accessoryRectangular, chart: false) == .rectangular)
        #expect(GlucoseLayout(family: .accessoryRectangular, chart: true) == .rectangularChart)
        #expect(GlucoseLayout(family: WidgetFamily.systemSmall, chart: false) == .small)
        #expect(GlucoseLayout.allCases.count == 4)
    }

    /// A button with the refresh symbol, or the whole widget where there is no room for one (11.6).
    @Test func everyLayoutCarriesTheRefreshControl() {
        #expect(GlucoseLayout.circular.refresh == .wholeWidget)
        for layout in [GlucoseLayout.rectangular, .rectangularChart, .small] {
            #expect(layout.refresh == .button, "\(layout)")
        }
        #expect(GlucoseLayout.refreshSymbol == "arrow.clockwise")
    }

    /// Each is labelled by its emoji alone, read out as a word, and its link opens its destination (11.1).
    @Test func onlyTheSmallLayoutHasTheThreeLinks() {
        let launchers = GlucoseLayout.small.launchers
        #expect(launchers.map(\.emoji) == ["🍔", "💉", "📷"])
        #expect(launchers.map(\.accessibilityLabel) == ["Carbs", "Insulin", "Capture"])
        #expect(launchers.map(\.destination) == [.entry(.intake), .entry(.insulin), .capture])
        for launcher in launchers {
            #expect(Destination(url: launcher.destination.url) == launcher.destination, "\(launcher)")
        }
        for layout in [GlucoseLayout.circular, .rectangular, .rectangularChart] {
            #expect(layout.launchers.isEmpty, "\(layout)")
        }
    }

    @Test func onlyTheChartLayoutDrawsTheLine() {
        #expect(GlucoseLayout.allCases.filter(\.drawsChart) == [.rectangularChart])
    }

    // MARK: Colour (9.4, 9.5)

    @Test func theValueTakesTheStatusTokenOnlyInFullColour() {
        #expect(GlucoseWidgetContent.valueColour(.low, in: .fullColor) == Color.glucoseLow)
        #expect(GlucoseWidgetContent.valueColour(.inRange, in: .fullColor) == Color.glucoseInRange)
        #expect(GlucoseWidgetContent.valueColour(.high, in: .fullColor) == Color.glucoseHigh)
        #expect(GlucoseWidgetContent.valueColour(nil, in: .fullColor) == nil)
        for status in [GlucoseStatus.low, .inRange, .high] {
            #expect(GlucoseWidgetContent.valueColour(status, in: .accented) == nil)
            #expect(GlucoseWidgetContent.valueColour(status, in: .vibrant) == nil)
        }
    }

    /// Rendered: a reading's status colour is on the widget in full colour and nowhere otherwise,
    /// and nothing coloured stands in for it (9.5).
    @Test(arguments: GlucoseLayout.allCases)
    func aReadingIsDrawnInItsStatusColourOnlyInFullColour(layout: GlucoseLayout) throws {
        for (mmol, hue) in [(3.0, Hue.red), (6.0, .green), (12.0, .amber)] {
            for trend in [Trend.rising, nil] {
                let full = try render(layout, entry(mmol, trend: trend), .fullColor)
                #expect(full.hues == [hue], "\(layout) \(mmol) full colour")
                for mode in [WidgetRenderingMode.accented, .vibrant] {
                    let plain = try render(layout, entry(mmol, trend: trend), mode)
                    #expect(plain.hues.isEmpty, "\(layout) \(mmol) \(mode)")
                    #expect(plain.drawn > 0, "\(layout) \(mmol) \(mode) draws the value")
                }
            }
        }
    }

    /// The arrow is drawn when there is a trend and not when there is none (11.1, 11.4).
    @Test(arguments: GlucoseLayout.allCases)
    func theTrendArrowAddsToWhatIsDrawn(layout: GlucoseLayout) throws {
        let with = try render(layout, entry(6.0, trend: .rising), .vibrant)
        let without = try render(layout, entry(6.0, trend: nil), .vibrant)

        #expect(with.drawn > without.drawn)
    }

    /// With no reading: `—` and the refresh control, in no colour, in every mode (11.3).
    @Test(arguments: GlucoseLayout.allCases)
    func withNoReadingLittleIsDrawnAndNothingIsColoured(layout: GlucoseLayout) throws {
        for mode in Self.modes {
            let empty = try render(layout, entry(nil), mode)
            let reading = try render(layout, entry(6.0, trend: .rising), mode)

            #expect(empty.hues.isEmpty, "\(layout) \(mode)")
            #expect(empty.drawn > 0, "\(layout) \(mode) draws the dash")
            #expect(empty.drawn < reading.drawn, "\(layout) \(mode) draws less than a reading does")
        }
    }

    /// The emoji are drawn in every mode, whether or not there is a reading.
    @Test func theSmallLayoutDrawsItsThreeButtonsInEveryMode() throws {
        for mode in Self.modes {
            for mmol in [6.0, nil] {
                let small = try render(.small, entry(mmol), mode)
                #expect(small.buttons.count == 3)
                #expect(small.buttons.allSatisfy { $0 > 500 }, "\(mode) \(String(describing: mmol)): \(small.buttons)")
            }
        }
    }

    // MARK: Rendering

    private enum Hue: String { case red, green, amber }

    private struct Rendered {
        /// How many pixels are not the background.
        var drawn = 0
        /// The same for each third of the small layout's button row, one emoji in each.
        var buttons: [Int] = []
        /// The status hues that a fair number of pixels have, the button row left out: the emoji
        /// keep their own colours in every mode.
        var hues: Set<Hue> = []
    }

    private func render(_ layout: GlucoseLayout, _ entry: GlucoseEntry, _ mode: WidgetRenderingMode) throws -> Rendered {
        // The sizes the system gives each layout inside its margins, near enough.
        let size = layout == .circular ? CGSize(width: 76, height: 76) : layout == .small ? CGSize(width: 138, height: 138) : CGSize(width: 172, height: 76)
        let view = GlucoseWidgetContent(entry: entry, layout: layout, renderingMode: mode)
            .frame(width: size.width, height: size.height)
            .background(Color.captureBackground)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        let (width, height) = (image.width, image.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        let row = layout.launchers.isEmpty ? height : height - Int(GlucoseLayout.launcherHeight * renderer.scale)
        var rendered = Rendered(buttons: layout.launchers.map { _ in 0 })
        var counts: [Hue: Int] = [:]
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let (red, green, blue) = (Int(pixels[index]), Int(pixels[index + 1]), Int(pixels[index + 2]))
            let (high, low) = (max(red, green, blue), min(red, green, blue))
            let (x, y) = (index / 4 % width, index / 4 / width)
            if high > 60 {
                rendered.drawn += 1
                if y >= row { rendered.buttons[x * rendered.buttons.count / width] += 1 }
            }
            guard y < row else { continue }
            guard high > 150, high - low > 100 else { continue }
            if green == high, red < 150 {
                counts[.green, default: 0] += 1
            } else if red == high, blue < 110 {
                // Red and amber differ in how much green they hold, at any brightness.
                counts[green * 100 < red * 45 ? .red : .amber, default: 0] += 1
            }
        }
        rendered.hues = Set(counts.filter { $0.value >= 20 }.keys)
        return rendered
    }
}
