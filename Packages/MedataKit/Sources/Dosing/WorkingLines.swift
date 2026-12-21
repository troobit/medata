import Foundation

/// One line of the working sheet (dosing section 7).
public struct WorkingLine: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case coverage, reduction, correction, remaining, uncovered
        /// One bolus, meal or intake behind the term above it.
        case item
        /// A missing input of the glucose correction (7.6).
        case absent
        /// A meal or intake with no bolus recorded. The sheet makes it a button that opens the
        /// insulin sheet at `time` (7.12).
        case unbolused(subject: UUID, time: Date)
        case removed, result, tier, marker
    }

    public var kind: Kind
    public var text: String
    /// A term's figure, shown beside its text.
    public var units: Tenths?

    public init(_ kind: Kind, _ text: String, units: Tenths? = nil) {
        self.kind = kind
        self.text = text
        self.units = units
    }
}

/// The working as lines of text: arithmetic and its inputs, and nothing else (7.9).
public enum WorkingLines {
    /// The lines of `working`, top to bottom. Times are `en_IE` in `zone`. The tier's name and
    /// the meal's markers are shown only where the page passes them (7.7).
    public static func make(_ working: DoseWorking, zone: TimeZone, tier: String? = nil, markers: [String] = []) -> [WorkingLine] {
        func time(_ instant: Date) -> String {
            instant.formatted(Date.FormatStyle(locale: locale, timeZone: zone).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        }
        var lines: [WorkingLine] = []

        if let coverage = working.coverage {
            let flag = coverage.ratioIsDefault ? " default" : ""
            lines.append(WorkingLine(.coverage, "\(coverage.grams) g · \(coverage.band.rawValue) \(coverage.ratio) g/U\(flag)", units: coverage.units))
        }

        let reduction = working.reduction
        if reduction.units != .zero {
            let activities = reduction.activities.map { "\($0.kind) at \(time($0.time.instant))" }
            lines.append(WorkingLine(.reduction, (["\(reduction.percent) %"] + activities).joined(separator: " · "), units: reduction.units))
        }

        let correction = working.correction
        if correction.units != .zero, let reading = correction.reading, let target = correction.target, let sensitivity = correction.sensitivity {
            lines.append(WorkingLine(
                .correction,
                "\(reading.value) \(reading.provenance.rawValue) at \(time(reading.time)) · target \(target) · \(correction.band.rawValue) \(sensitivity) mmol/L per U",
                units: correction.units
            ))
        }
        lines += correction.absent.map { WorkingLine(.absent, absent[$0] ?? $0.rawValue) }

        if working.remaining.units != .zero {
            lines.append(WorkingLine(.remaining, "insulin remaining", units: working.remaining.units))
            lines += working.remaining.items.map { item in
                WorkingLine(.item, "\(item.units) U at \(time(item.time.instant)) × \(fraction(item.fraction))")
            }
        }

        if working.uncovered.units != .zero {
            lines.append(WorkingLine(.uncovered, "carbohydrate not yet covered", units: working.uncovered.units))
            lines += working.uncovered.items.map { item in
                if case .assumed(_, let units, let at) = item.source {
                    return WorkingLine(.item, "assumed usual meal \(item.grams) g · \(units) U at \(time(at.instant))")
                }
                let reduced = item.reductionPercent > 0 ? " − \(item.reductionPercent) %" : ""
                return WorkingLine(.item, "\(item.grams) g ÷ \(item.ratio) g/U\(reduced) × \(fraction(item.fraction))")
            }
        }

        lines += working.unbolused.map { item in
            WorkingLine(
                .unbolused(subject: item.id, time: item.time.instant),
                "no bolus recorded for \(item.grams) g at \(time(item.time.instant))"
            )
        }

        if working.removed > .zero {
            lines.append(WorkingLine(.removed, "removed", units: working.removed))
        }
        lines.append(WorkingLine(.result, result(working)))

        if let tier {
            lines.append(WorkingLine(.tier, tier))
        }
        lines += markers.map { WorkingLine(.marker, $0) }
        return lines
    }

    /// The terms with their signs, the result and the rounding: `12.0 − 1.4 = 10.6 → 11 U`. A
    /// removed amount is a term, so the terms always sum to the figure (7.1). The dose is not
    /// capped (7.8).
    private static func result(_ working: DoseWorking) -> String {
        let signed = [
            working.coverage?.units ?? .zero, .zero - working.reduction.units, working.correction.units,
            .zero - working.remaining.units, working.uncovered.units, working.removed,
        ].filter { $0 != .zero }
        let rounding = "\(working.result) → \(working.suggested) U"
        guard signed.count > 1 else { return rounding }
        let sum = signed.dropFirst().reduce("\(signed[0])") { text, term in
            text + (term < .zero ? " − \(Tenths.zero - term)" : " + \(term)")
        }
        return "\(sum) = \(rounding)"
    }

    private static let locale = Locale(identifier: "en_IE")

    private static let absent: [AbsentInput: String] = [
        .target: "no target", .sensitivity: "no sensitivity", .reading: "no reading in 30 min",
    ]

    /// To three places, whatever the device's locale.
    private static func fraction(_ value: Double) -> String {
        String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}
