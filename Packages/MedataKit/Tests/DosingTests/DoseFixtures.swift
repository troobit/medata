import Foundation
import Records
@testable import Dosing

/// A local time on 2027-01-15, `day` days later, in a zone `offset` minutes east of UTC.
func at(_ hour: Int, _ minute: Int = 0, day: Int = 0, offset: Int = 0) -> LocalInstant {
    LocalInstant(base + Double(((day * 24 + hour - 8) * 60 + minute - offset) * 60), utcOffsetMinutes: offset)
}

extension LocalInstant {
    /// The time `minutes` later, or earlier where negative.
    func adding(minutes: Double) -> LocalInstant {
        LocalInstant(instant + minutes * 60, utcOffsetMinutes: utcOffsetMinutes)
    }

    func adding(milliseconds: Int64) -> LocalInstant {
        LocalInstant(Date(milliseconds: instant.milliseconds + milliseconds), utcOffsetMinutes: utcOffsetMinutes)
    }
}

/// An identity that is the same in every run, for the golden files.
func id(_ number: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-4000-8000-%012X", number))!
}

func units(_ value: Double) -> Tenths {
    tenths(value)
}

func bolus(_ units: Int, at time: LocalInstant, id number: Int = 1) -> Bolus {
    Bolus(id: id(number), time: time, units: units)
}

func intake(_ grams: Int?, at time: LocalInstant, id number: Int = 101) -> CarbohydrateEvent {
    CarbohydrateEvent(id: id(number), kind: .intake, time: time, grams: grams)
}

func activity(_ kind: ActivityKind, at time: LocalInstant, id number: Int = 201) -> Activity {
    Activity(id: id(number), kind: kind, time: time)
}

func reading(_ value: Double, at time: LocalInstant, provenance: GlucoseReading.Provenance = .cgm) -> GlucoseReading {
    GlucoseReading(seq: 7, value: tenths(value), time: time.instant, provenance: provenance)
}

/// A scheduled dose at a local time, on unless said otherwise. It counts from `from`.
func scheduled(
    _ hour: Int, _ minute: Int = 0, units: Int = 15, kind: InsulinKind = .basal, isOn: Bool = true, from: Date? = nil,
    loggedThrough: Date? = nil, id number: Int = 301
) -> ScheduledDose {
    var dose = ScheduledDose(id: id(number), minuteOfDay: hour * 60 + minute, units: units, kind: kind, isOn: isOn)
    dose.effectiveFrom = from
    dose.loggedThrough = loggedThrough
    return dose
}

extension DoseInputs {
    /// The example of dosing section 1, with the design's fixture.
    static let workedTable = DoseInputs(
        subject: Subject(id: id(100), time: at(7, 30), grams: 60), reference: at(7, 30),
        settings: DoseSettings(
            sensitivities: [.breakfast: Tenths(raw: 25)], target: Tenths(raw: 60), reductions: [.run: 10]
        ),
        glucose: reading(9.5, at: at(7, 25)), boluses: [bolus(4, at: at(5, 30))], carbohydrate: [intake(20, at: at(5, 30))],
        activities: [activity(.run, at: at(6, 30))]
    )

    /// A correction at a time, with no input set: a lunch at 10.0 g/U around it.
    static func correction(at reference: LocalInstant = at(13)) -> DoseInputs {
        DoseInputs(subject: nil, reference: reference, settings: DoseSettings())
    }

    /// The inputs with some of them changed.
    func with(_ change: (inout DoseInputs) -> Void) -> DoseInputs {
        var inputs = self
        change(&inputs)
        return inputs
    }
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

extension DoseInputs {
    /// Inputs in their ranges, each optional one absent about one time in four, with events before
    /// and after the reference and outside every window.
    static func random(using generator: inout Seeded) -> DoseInputs {
        func whole(_ range: ClosedRange<Int>) -> Int { Int.random(in: range, using: &generator) }
        func maybe<T>(_ value: T) -> T? { whole(0...3) == 0 ? nil : value }
        func time(_ minutes: ClosedRange<Int>) -> LocalInstant {
            LocalInstant(reference.instant + Double(whole(minutes)) * 60, utcOffsetMinutes: whole(-12...14) * 60)
        }
        let reference = LocalInstant(base + Double(whole(0...1439)) * 60 + Double(whole(0...59_999)) / 1000, utcOffsetMinutes: whole(-12...14) * 60)
        var settings = DoseSettings(target: maybe(Tenths(raw: whole(40...100))), lookbackHours: whole(1...72))
        for band in Band.allCases {
            settings.ratios[band] = maybe(Tenths(raw: whole(10...600)))
            settings.sensitivities[band] = maybe(Tenths(raw: whole(1...200)))
        }
        for kind in ActivityKind.allCases {
            settings.reductions[kind] = maybe(whole(0...100))
        }
        settings.usualMeal = maybe(UsualMeal(startMinute: whole(0...1439), endMinute: whole(0...1439), grams: whole(1...999)))
        return DoseInputs(
            subject: maybe(Subject(id: maybe(id(101)), time: time(-60...0), grams: whole(0...300))), reference: reference, settings: settings,
            glucose: maybe(reading(Double(whole(10...300)) / 10, at: time(-35...0))),
            boluses: (0..<whole(0...6)).map { bolus(whole(1...20), at: time(-405...45), id: 1 + $0) },
            carbohydrate: (0..<whole(0...6)).map { intake(maybe(whole(0...150)), at: time(-405...45), id: 101 + $0) },
            activities: (0..<whole(0...4)).map { activity(ActivityKind.allCases[whole(0...6)], at: time(-4680...0), id: 201 + $0) }
        )
    }
}
