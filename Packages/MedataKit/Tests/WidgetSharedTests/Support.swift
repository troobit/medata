import Foundation
@testable import WidgetShared

/// 2027-01-15 08:00:00 UTC, a whole minute. Offsets of whole seconds from it are exact.
let base = Date(timeIntervalSince1970: 1_800_000_000)

func minutes(_ count: Double) -> TimeInterval { count * 60 }

func cgm(_ mmol: Double, at time: Date, seq: Int64? = nil) -> GlucosePoint {
    GlucosePoint(time: time, mmol: mmol, provenance: .cgm, seq: seq)
}

func bgl(_ mmol: Double, at time: Date, seq: Int64? = nil) -> GlucosePoint {
    GlucosePoint(time: time, mmol: mmol, provenance: .bgl, seq: seq)
}

/// A repeatable source of random numbers (SplitMix64), so a property test that fails can be run again.
struct Seeded: RandomNumberGenerator {
    private var state: UInt64

    init(_ seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Points of both provenances at whole seconds within an hour either side of `base`, values to one decimal place.
func randomPoints(_ count: Int, using generator: inout Seeded) -> [GlucosePoint] {
    (0..<count).map { index in
        GlucosePoint(
            time: base + Double(Int.random(in: -3600...3600, using: &generator)),
            mmol: Double(Int.random(in: 20...250, using: &generator)) / 10,
            provenance: Bool.random(using: &generator) ? .cgm : .bgl,
            seq: Int64(index)
        )
    }
}
