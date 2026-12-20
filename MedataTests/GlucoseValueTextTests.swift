import Foundation
@testable import Medata
import SwiftUI
import Testing
import Tokens
import WidgetShared

/// The glucose value in its status colour (glucose 9.4, 9.6): the colour is the status token and
/// nothing else is added, whatever the reading's age.
@MainActor
struct GlucoseValueTextTests {
    private let target = TargetRange(lower: 3.9, upper: 10.0)

    private func display(_ mmol: Double, age: TimeInterval = 60, target: TargetRange? = nil) -> GlucoseDisplay {
        let point = GlucosePoint(time: Date.now - age, mmol: mmol, provenance: .cgm, seq: 1)
        return GlucoseDisplay(CurrentGlucose(point: point, trend: nil), target: target ?? self.target)
    }

    @Test func eachStatusTakesItsToken() {
        #expect(GlucoseValueText(display(3.8)).colour == Color.glucoseLow)
        #expect(GlucoseValueText(display(3.9)).colour == Color.glucoseInRange)
        #expect(GlucoseValueText(display(10.0)).colour == Color.glucoseInRange)
        #expect(GlucoseValueText(display(10.1)).colour == Color.glucoseHigh)
    }

    @Test(arguments: [60.0, 3600.0, 604_800.0])
    func aReadingOfAnyAgeKeepsItsStatusColour(age: TimeInterval) {
        #expect(GlucoseValueText(display(3.0, age: age)).colour == Color.glucoseLow)
    }

    @Test func theTextIsTheValueAlone() {
        let text = GlucoseValueText(display(12.3))

        #expect(text.text == "12.3")
    }

    @Test func noReadingIsTheDashInNoStatusColour() {
        let text = GlucoseValueText(GlucoseDisplay(nil, target: target))

        #expect(text.text == "—")
        #expect(text.colour == Color.textPrimary)
    }

    @Test func aChangedTargetRangeChangesTheColour() {
        #expect(GlucoseValueText(display(4.0)).colour == Color.glucoseInRange)
        #expect(GlucoseValueText(display(4.0, target: TargetRange(lower: 4.1, upper: 10.0))).colour == Color.glucoseLow)
        #expect(GlucoseValueText(display(7.0, target: TargetRange(lower: 3.9, upper: 6.5))).colour == Color.glucoseHigh)
    }

    /// A Records row gives its own text, with the unit, and the reading's status.
    @Test func aRowsTextTakesTheStatusColour() {
        let text = GlucoseValueText("6.2 mmol/L", status: .high)

        #expect(text.text == "6.2 mmol/L")
        #expect(text.colour == Color.glucoseHigh)
    }
}
