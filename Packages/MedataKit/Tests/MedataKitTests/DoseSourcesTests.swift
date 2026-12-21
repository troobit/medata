import Dosing
import Foundation
import Testing
import WidgetShared
@testable import MedataKit

/// How glucose's current reading reaches dosing (dosing design, Data that crosses module boundaries).
struct DoseSourcesTests {
    private let time = Date(timeIntervalSince1970: 1_800_000_000)

    @Test(arguments: [(Provenance.cgm, GlucoseReading.Provenance.cgm), (.bgl, .bgl)])
    func aStoredPointBecomesAReadingInTenthsWithItsSeqTimeAndProvenance(from: Provenance, to: GlucoseReading.Provenance) {
        let point = GlucosePoint(time: time, mmol: 12.4, provenance: from, seq: 41)
        #expect(GlucoseReading(point) == GlucoseReading(seq: 41, value: Tenths(raw: 124), time: time, provenance: to))
    }

    /// 5.7 is held as 5.7000000000000002 and 8.3 as 8.3000000000000007; each is its own tenth.
    @Test(arguments: [(5.7, 57), (8.3, 83), (10.0, 100), (0.1, 1)])
    func theValueIsTheNearestTenth(mmol: Double, tenths: Int) {
        #expect(GlucoseReading(GlucosePoint(time: time, mmol: mmol, provenance: .cgm, seq: 1))?.value == Tenths(raw: tenths))
    }

    @Test func aPointWithNoSeqIsNoReading() {
        #expect(GlucoseReading(GlucosePoint(time: time, mmol: 6.0, provenance: .cgm, seq: nil)) == nil)
    }
}
