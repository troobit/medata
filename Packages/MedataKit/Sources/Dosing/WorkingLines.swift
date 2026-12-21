import Foundation
import Records

/// One line of the working (dosing section 7).
public struct WorkingLine: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case coverage, reduction, correction, absent, remaining, uncovered
        /// A tap on it opens the insulin sheet for this meal or intake (7.12).
        case unbolused(DoseWorking.Unbolused)
        case removed, result, tier, marker
    }

    public let kind: Kind
    public let text: String
    /// What the line adds to the result, with its sign; nil where it adds nothing.
    public let units: String?
    /// What the figure was worked out from.
    public let details: [String]

    init(_ kind: Kind, _ text: String, units: String? = nil, _ details: [String] = []) {
        self.kind = kind
        self.text = text
        self.units = units
        self.details = details
    }
}

/// The working of a suggested dose as text: arithmetic and its inputs, and nothing else (7.9).
public enum WorkingLines {
    /// Times are shown in `zone`. `tier` and `markers` are a meal's, from the page that shows it (7.7).
    public static func make(_ working: DoseWorking, zone: TimeZone, tier: String?, markers: [String]) -> [WorkingLine] {
        func time(_ date: Date) -> String { EventText.time(date, zone: zone) }
        /// The terms of the result line, each with its sign.
        var terms: [Tenths] = []
        var lines: [WorkingLine] = []
        /// Adds a term's line, unless the term is 0.
        func add(_ kind: WorkingLine.Kind, _ text: String, _ units: Tenths, _ details: [String] = []) {
            guard units.raw != 0 else { return }
            terms.append(units)
            lines.append(WorkingLine(kind, text, units: signed(units), details))
        }

        // The coverage is shown whatever it is, and leads the result line, so it has no sign (7.1).
        if let coverage = working.coverage {
            terms.append(coverage.units)
            lines.append(WorkingLine(.coverage, "Meal coverage", units: coverage.units.text, [
                "\(coverage.grams) g · \(ratio(coverage.ratio, coverage.ratioIsDefault)) · \(coverage.band.rawValue)",
            ]))
        }

        let reduction = working.reduction
        add(.reduction, "Activity reduction", reduction.units.negated, ["\(reduction.percent) %"] + reduction.activities.map { activity in
            // The lookback reaches into other days, where a time alone would mislead.
            let ended = activity.time.instant
            let sameDay = calendar(zone).isDate(ended, inSameDayAs: working.reference.instant)
            return "\(EventText.activityKind(activity.kind.rawValue)) \(sameDay ? time(ended) : EventText.dateTime(ended, zone: zone))"
        })

        let correction = working.correction
        if let reading = correction.reading, let target = correction.target, let sensitivity = correction.sensitivity {
            add(.correction, "Glucose correction", correction.units, [
                "\(reading.value.text) mmol/L \(reading.provenance.rawValue) at \(time(reading.time))", "target \(target.text) mmol/L",
                "\(sensitivity.text) mmol/L per U · \(correction.band.rawValue)",
            ])
        }
        lines += correction.absent.map { WorkingLine(.absent, name(of: $0)) }

        add(.remaining, "Insulin remaining", working.remaining.units.negated, working.remaining.items.map { item in
            "\(item.units) U at \(time(item.time.instant)) · \(fraction(item.fraction))"
        })
        add(.uncovered, "Carbohydrate not yet covered", working.uncovered.units, working.uncovered.items.map { item in
            let what = switch item.source {
            case .stored: "\(item.grams) g at \(time(item.time.instant))"
            case .assumed(_, let units, let taken): "assumed usual meal \(item.grams) g · \(units) U at \(time(taken.instant))"
            }
            let less = item.reductionPercent == 0 ? [] : ["−\(item.reductionPercent) %"]
            return ([what, ratio(item.ratio, item.ratioIsDefault)] + less + [fraction(item.fraction)]).joined(separator: " · ")
        })

        lines += working.unbolused.map { item in
            WorkingLine(.unbolused(item), "no bolus recorded for \(item.grams) g at \(time(item.time.instant))")
        }
        add(.removed, "Raised to 0 U", working.removed)
        lines.append(WorkingLine(.result, "\(sum(terms, working.result)) → \(working.suggested) U"))

        lines += tier.map { [WorkingLine(.tier, $0)] } ?? []
        lines += markers.map { WorkingLine(.marker, $0) }
        return lines
    }

    /// `12.0 − 1.4 = 10.6`; the result alone where there are no terms to add.
    private static func sum(_ terms: [Tenths], _ result: Tenths) -> String {
        guard let first = terms.first, terms.count > 1 else { return result.text }
        return terms.dropFirst().reduce(first.text) { text, term in
            "\(text) \(term.raw < 0 ? "−" : "+") \(term.raw < 0 ? term.negated.text : term.text)"
        } + " = \(result.text)"
    }

    /// `+1.4` or `−1.2`.
    private static func signed(_ units: Tenths) -> String {
        units.raw < 0 ? units.text : "+\(units.text)"
    }

    /// `5.0 g/U`, or `5.0 g/U default` for one the user has not set (7.2).
    private static func ratio(_ ratio: Tenths, _ isDefault: Bool) -> String {
        "\(ratio.text) g/U\(isDefault ? " default" : "")"
    }

    private static func fraction(_ fraction: Double) -> String {
        "× \(String(format: "%.3f", fraction))"
    }

    private static func name(of input: AbsentInput) -> String {
        switch input {
        case .target: "no target"
        case .sensitivity: "no sensitivity"
        case .reading: "no reading in 30 min"
        }
    }

    private static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }
}
