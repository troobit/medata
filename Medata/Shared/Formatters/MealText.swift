import Estimation
import FoodLookup
import Foundation
import Records

/// What the review, meal detail and their rows read of a meal. Values are stored unrounded; this
/// is the one place they are rounded: grams and cm³ to the nearest whole number, servings to the
/// nearest half unit (estimation 5.2, 9.4). The copy is `visual/pages/meal-review.md`'s.
nonisolated enum MealText {
    static let corrected = "corrected"
    static let added = "added"
    static let placeholderEstimate = "Placeholder estimate"

    /// `180 g`.
    static func grams(_ grams: Double) -> String {
        "\(whole(grams)) g"
    }

    /// `90 cm³`.
    static func volume(_ volume: Double) -> String {
        "\(whole(volume)) cm³"
    }

    /// `47 g carbs`.
    static func total(_ carbohydrate: Double) -> String {
        "\(whole(carbohydrate)) g carbs"
    }

    /// `estimated 160 g`.
    static func estimated(_ grams: Int) -> String {
        "estimated \(grams) g"
    }

    /// `2 merged`: how many parts a merged row has (10.15).
    static func merged(_ parts: Int) -> String {
        "\(parts) merged"
    }

    /// `Merges with row 1`, on a food in a sheet whose choice would merge with that row (10.16).
    static func merges(with row: Int) -> String {
        "Merges with row \(row)"
    }

    /// The lines beneath a food row's name, as `2 merged` and `estimated 160 g`.
    static func captions(_ caption: MealState.Caption) -> [String] {
        [caption.merged.map(merged), caption.added ? added : nil, caption.estimatedGrams.map(estimated)].compactMap(\.self)
    }

    /// `≈ 214 g on plate`, followed by ` · 12 g fat` with a fat total (9.1).
    static func massLine(plate: Double, fat: Double?) -> String {
        "≈ \(grams(plate)) on plate" + (fat.map { " · \(grams($0)) fat" } ?? "")
    }

    /// `Record 47 g`, or `Record` with no total (9.5).
    static func record(_ total: Double?) -> String {
        total.map { "Record \(grams($0))" } ?? "Record"
    }

    /// `≈ 2 potatoes · 180 g`, or the grams alone for a food with no serving (9.4).
    static func amount(_ amount: Double, serving: Serving?) -> String {
        guard let serving, serving.gramsPerUnit > 0 else { return grams(amount) }
        let halves = Int((amount / serving.gramsPerUnit * 2).rounded())
        let count = halves.isMultiple(of: 2) ? "\(halves / 2)" : halves == 1 ? "½" : "\(halves / 2)½"
        return "≈ \(count) \(halves == 1 || halves == 2 ? serving.unit : serving.plural) · \(grams(amount))"
    }

    /// `1-VIEW · depth · 25 Aug 2026, 14:32`, with no method where the meal has none (11.1).
    static func captureLine(path: CapturePath, method: MethodName?, time: Date, zone: TimeZone = .current) -> String {
        ([path == .oneView ? "1-VIEW" : "2-VIEW", method?.rawValue].compactMap { $0 } + [EventText.dateTime(time, zone: zone)])
            .joined(separator: " · ")
    }

    static func fraction(_ fraction: Fraction) -> String {
        switch fraction {
        case .all: "All"
        case .threeQuarters: "¾"
        case .half: "½"
        case .quarter: "¼"
        }
    }

    static func signal(_ signal: Signal) -> String {
        switch signal {
        case .calibrationFull: "Uncalibrated estimate"
        case .calibrationSoftened: "Calibration unverified"
        case .liquidOverEstimate: "Liquid · may be over-estimated"
        case .liquidNotEstimated: "Liquid · not estimated"
        case .unknownRegion: "Unknown region · not in total"
        case .withoutMeasurements: "Made without measurements"
        }
    }

    // MARK: a looked-up food (lookup 2.1, 2.3, 2.5)

    /// The lines of its working: the grams from a serving or a volume, each with their source, then
    /// the carbohydrate and its source. Grams and figures are shown as they are. The carbohydrate,
    /// and the grams a volume comes to, are rounded, each from the unrounded figures.
    static func working(_ match: FoodMatch) -> [String] {
        var lines: [String] = []
        if let amount = match.amount, let total = amount.grams, let source = amount.source {
            if let millilitres = amount.millilitres {
                lines.append("\(number(millilitres)) ml × \(number(total / millilitres)) g per ml = \(grams(total))")
            } else {
                lines.append("\(number(amount.servings)) × \(number(total / amount.servings)) g = \(number(total)) g")
            }
            lines.append(source.name)
        }
        if let amount = match.amount, let carbohydrate = match.carbohydrate {
            let times = switch match.figure {
            // A volume's grams are the rounded result of the line above.
            case .per100Grams: amount.grams.map { amount.millilitres == nil ? "\(number($0)) g" : grams($0) } ?? ""
            case .perServing: number(amount.servings)
            }
            lines.append("\(times) × \(figure(match.figure)) = \(grams(carbohydrate))")
        } else {
            lines.append("\(figure(match.figure)) · amount missing")
        }
        lines.append(match.source.name)
        return lines
    }

    /// `38 g carbs`; where the amount is missing, what the source gives, as `47.8 g per 100 g`.
    static func figure(_ match: FoodMatch) -> String {
        match.carbohydrate.map(total) ?? figure(match.figure)
    }

    /// `200 g`, `100 g · usual serving`, `2 servings` or `amount missing`.
    static func portion(_ amount: MatchedAmount?) -> String {
        guard let amount else { return "amount missing" }
        guard let total = amount.grams else { return "\(number(amount.servings)) \(amount.servings == 1 ? "serving" : "servings")" }
        return grams(total) + (amount.isStated ? "" : " · usual serving")
    }

    private static func figure(_ figure: NutrientFigure) -> String {
        switch figure {
        case .per100Grams(let value): "\(number(value)) g per 100 g"
        case .perServing(let value): "\(number(value)) g per serving"
        }
    }

    /// Up to three decimals, without trailing zeros.
    private static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...3)).grouping(.never))
    }

    static func whole(_ value: Double) -> Int {
        MealState.whole(value)
    }
}

/// The name `Save as quick-add` is filled with (estimation 10.14).
nonisolated enum QuickAddName {
    /// The first two names joined by ` + `, then ` +N` for N further foods; each name cut at its first comma, and the
    /// whole at the longest name a preset may have.
    static func make(_ names: [String]) -> String {
        let cut = names.map { String($0.prefix { $0 != "," }).trimmingCharacters(in: .whitespaces) }
        let name = cut.prefix(2).joined(separator: " + ") + (cut.count > 2 ? " +\(cut.count - 2)" : "")
        return String(name.prefix(Presets.nameLimit))
    }

    /// The preset's range for carbohydrate (records 4.1); outside it the action is disabled.
    static func allows(_ total: Double?) -> Bool {
        total.map { (1...999).contains(MealText.whole($0)) } ?? false
    }
}
