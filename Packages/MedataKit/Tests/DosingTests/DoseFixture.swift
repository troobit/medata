import Foundation
@testable import Dosing

/// 2027-01-15 00:00:00 UTC. Times in these tests are whole seconds from it, which a `Date` holds exactly.
let midnight = Date(timeIntervalSince1970: 1_799_971_200)

/// A local time on that day, in a zone `offset` minutes east of UTC.
func at(_ hour: Int, _ minute: Int, offset: Int = 0) -> LocalInstant {
    LocalInstant(midnight + Double(hour * 60 + minute - offset) * 60, utcOffsetMinutes: offset)
}

extension LocalInstant {
    func adding(minutes: Double) -> LocalInstant {
        LocalInstant(instant + minutes * 60, utcOffsetMinutes: utcOffsetMinutes)
    }
}

/// An identity that reads the same in every run.
func id(_ number: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-4000-8000-%012X", number)) ?? UUID()
}

func bolus(_ number: Int, _ units: Int, _ time: LocalInstant) -> Bolus {
    Bolus(id: id(number), time: time, units: units)
}

func intake(_ number: Int, _ grams: Int?, _ time: LocalInstant) -> CarbohydrateEvent {
    CarbohydrateEvent(id: id(number), kind: .intake, time: time, grams: grams)
}

func activity(_ number: Int, _ kind: String, _ time: LocalInstant) -> Activity {
    Activity(id: id(number), kind: kind, time: time)
}

func reading(_ raw: Int, _ time: LocalInstant, _ provenance: GlucoseReading.Provenance = .cgm, seq: Int64 = 1) -> GlucoseReading {
    GlucoseReading(seq: seq, value: Tenths(raw: raw), time: time.instant, provenance: provenance)
}

enum DoseFixture {
    /// The design's fixture for the worked table of requirements section 1: reference 07:30, a
    /// 60 g subject, ratios unset, breakfast sensitivity 2.5, target 6.0, `cgm` 9.5 at 07:25, run at
    /// 10 per cent with one run ended 06:30, and a 20 g intake and a 4 U bolus at 05:30.
    static let worked = DoseInputs(
        subject: Subject(time: at(7, 30), grams: 60), reference: at(7, 30),
        settings: DoseSettings(sensitivities: [.breakfast: Tenths(raw: 25)], target: Tenths(raw: 60), reductions: ["run": 10]),
        glucose: reading(95, at(7, 25)),
        boluses: [bolus(1, 4, at(5, 30))],
        carbohydrate: [intake(2, 20, at(5, 30))],
        activities: [activity(3, "run", at(6, 30))]
    )

    /// A correction at 13:00 with everything for the glucose term set and nothing else recorded.
    static func correction(glucose raw: Int = 100) -> DoseInputs {
        DoseInputs(
            subject: nil, reference: at(13, 0),
            settings: DoseSettings(sensitivities: [.lunch: Tenths(raw: 20)], target: Tenths(raw: 60)),
            glucose: reading(raw, at(12, 55))
        )
    }

    /// A 60 g subject at 13:00 with nothing set and nothing recorded: 6.0 U at the default ratio.
    static let plain = DoseInputs(subject: Subject(time: at(13, 0), grams: 60), reference: at(13, 0), settings: DoseSettings())
}

/// The five terms of a working, in tenths, in the order they are added.
func terms(_ working: DoseWorking) -> [Int] {
    [working.coverage?.units.raw ?? 0, working.reduction.units.raw, working.correction.units.raw, working.remaining.units.raw, working.uncovered.units.raw]
}
