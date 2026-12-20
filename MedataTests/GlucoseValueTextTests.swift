import Foundation
import Glucose
@testable import Medata
import Platform
import Records
import SwiftUI
import Testing
import Tokens
import UIKit
import WidgetShared

/// The glucose value in its status colour (glucose 9.4, 9.6), and Home's header following the
/// target range (9.2, 10.1).
@MainActor
struct GlucoseValueTextTests {
    private static let range = TargetRange(lower: 3.9, upper: 10.0)

    @Test(arguments: [(GlucoseStatus.low, Color.glucoseLow), (.inRange, .glucoseInRange), (.high, .glucoseHigh)])
    func theValueTakesItsStatusToken(status: GlucoseStatus, token: Color) {
        #expect(GlucoseValueText.colour(status) == token)
    }

    @Test func noReadingTakesNoStatusColour() {
        #expect(GlucoseValueText.colour(nil) == Color.textPrimary)
    }

    /// A reading two years old keeps its status colour; the age says how old it is.
    @Test func aReadingOfAnyAgeIsDrawnInItsStatusColour() {
        let old = GlucosePoint(time: Date.now.addingTimeInterval(-2 * 365 * 86_400), mmol: 3.1, provenance: .bgl, seq: 1)
        let display = GlucoseDisplay(CurrentGlucose(point: old, trend: nil), target: Self.range)
        #expect(GlucoseValueText.colour(display.status) == Color.glucoseLow)
    }

    /// The element draws exactly the value in the token's colour, so it adds no glyph or label.
    @Test(arguments: [(GlucoseStatus.low, Color.glucoseLow), (.inRange, .glucoseInRange), (.high, .glucoseHigh)])
    func itDrawsTheValueAloneInItsColour(status: GlucoseStatus, token: Color) throws {
        let drawn = try pixels(of: GlucoseValueText("12.4", status: status).font(.largeNumber))
        let plain = try pixels(of: Text("12.4").foregroundStyle(token).font(.largeNumber))
        #expect(drawn == plain)
        #expect(drawn.contains { $0 != 0 }, "something is drawn")
    }

    // MARK: Home's header

    /// Home recolours the value when the target range changes, with no further action (9.2): the
    /// header's display reads the range, so a change of it is observed.
    @Test func homesDisplayFollowsTheTargetRange() throws {
        let fixture = try EntryFixture()
        let container = FileManager.default.temporaryDirectory.appending(path: "GlucoseValueTextTests-\(UUID())")
        let suite = "GlucoseValueTextTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: container)
            defaults.removePersistentDomain(forName: suite)
        }
        _ = try fixture.storage.database.write { db in
            try fixture.log.insert([ReadingDraft(time: .now.addingTimeInterval(-120), value: 8.0, kind: "cgm", mark: "sensor")], in: db)
        }
        let service = GlucoseService(storage: fixture.storage, eventLog: fixture.log, defaults: defaults, container: container, reloadWidgets: {})
        #expect(HomePage.display(service, at: .now).status == .inRange)

        nonisolated(unsafe) var changed = false
        _ = withObservationTracking {
            HomePage.display(service, at: .now)
        } onChange: {
            changed = true
        }
        service.settings.target = TargetRange(lower: 3.9, upper: 7.5)

        #expect(changed, "the header is drawn again")
        #expect(HomePage.display(service, at: .now).status == .high)
    }

    // MARK: Rendering

    /// The view's pixels, drawn at scale 1 in the dark appearance.
    private func pixels(of view: some View) throws -> [UInt8] {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark).frame(width: 120, height: 60))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        try #require(drawn)
        return data
    }
}
