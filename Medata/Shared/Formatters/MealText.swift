import Estimation
import FoodLookup
import Foundation
import Records

/// What the review, meal detail and their rows read of a meal. Values are stored unrounded; this is
/// where they are rounded for show: grams and cm³ to the nearest whole number, servings to the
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

    /// The line said of a looked-up food (voice 2.1, 2.2): `Muffin, 160 g: 76 g carbohydrate, CoFID 2021`, and
    /// `Muffin, 100 g (usual serving): 48 g carbohydrate, CoFID 2021` where no amount was said. A match whose
    /// source gives no weight is said without one. `carbohydrate` is the stored figure.
    static func spoken(_ match: FoodMatch, carbohydrate: Int) -> String {
        let weight = match.amount?.grams.map { ", \(grams($0))" } ?? ""
        let usual = match.amount?.isStated == false ? " (usual serving)" : ""
        return "\(match.food)\(weight)\(usual): \(carbohydrate) g carbohydrate, \(match.source.name)"
    }

    static func whole(_ value: Double) -> Int {
        MealState.whole(value)
    }

    // MARK: a looked-up food (lookup 2.1, 2.3, 2.5)

    /// `80 g`, `100 g · usual serving` where the user gave no amount, `568 ml` for a drink labelled by volume, or
    /// `2 servings` where the source gives no weight. With the amount missing, the figure as the source gives it.
    static func amount(_ match: FoodMatch) -> String {
        guard let amount = match.amount, match.carbohydrate != nil else { return missingAmount(match.figure) }
        let usual = amount.isStated ? nil : "usual serving"
        let servings = amount.isStated ? "\(exact(amount.servings)) \(amount.servings == 1 ? "serving" : "servings")" : nil
        return [amount.grams.map(grams) ?? amount.millilitres.map { "\(exact($0)) ml" } ?? servings, usual].compactMap(\.self).joined(separator: " · ")
    }

    /// How a match's carbohydrate is worked out, a step or a source on each line; the last is the figure's source.
    static func working(_ match: FoodMatch) -> [String] {
        guard let amount = match.amount, let carbohydrate = match.carbohydrate else {
            return [missingAmount(match.figure), match.source.name]
        }
        var lines: [String] = []
        var weight = amount.grams.map(exact) ?? ""
        if let total = amount.grams, let source = amount.source {
            if let millilitres = amount.millilitres {
                weight = "\(whole(total))"
                lines = ["\(exact(millilitres)) ml × \(exact(total / millilitres)) g per ml = \(weight) g", source.name]
            } else {
                lines = ["\(exact(amount.servings)) × \(exact(total / amount.servings)) g = \(weight) g", source.name]
            }
        } else if let total = amount.millilitres, let source = amount.source {
            lines = ["\(exact(amount.servings)) × \(exact(total / amount.servings)) ml = \(exact(total)) ml", source.name]
        }
        let multiplied = switch match.figure {
        case .per100Grams: "\(weight) g"
        case .perServing: exact(amount.servings)
        case .per100Millilitres: "\(amount.millilitres.map(exact) ?? "") ml"
        }
        return lines + ["\(multiplied) × \(figure(match.figure)) = \(grams(carbohydrate))", match.source.name]
    }

    /// `47.8 g per 100 g`.
    private static func figure(_ figure: NutrientFigure) -> String {
        switch figure {
        case .per100Grams(let value): "\(exact(value)) g per 100 g"
        case .perServing(let value): "\(exact(value)) g per serving"
        case .per100Millilitres(let value): "\(exact(value)) g per 100 ml"
        }
    }

    private static func missingAmount(_ figure: NutrientFigure) -> String {
        "\(self.figure(figure)) · amount missing"
    }

    /// A figure as its source gives it, with no trailing zeros.
    private static func exact(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...3)).grouping(.never).locale(Locale(identifier: "en_IE")))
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

    /// The name a stored meal or intake has (voice 9.1): an intake's `food`, or `make` of the foods its meal's
    /// event lists. Nil where it has none.
    static func name(of event: Event) -> String? {
        guard event.type == .meal else { return event.type == .intake ? event.food : nil }
        guard case .array(let foods) = event.detail["foods"] else { return nil }
        let names = foods.compactMap { if case .string(let name) = $0 { name } else { nil } }
        return names.isEmpty ? nil : make(names)
    }

    /// The quick add of a stored record under `name` (voice 9.1): an intake's carbohydrate, protein, fat and
    /// alcohol, or the total a meal's event shows with no macros (records 4.7). It names no record. Throws
    /// `EntryError.outOfRange` where the name or the figures are not ones a preset may have.
    static func preset(from event: Event, name: String) throws -> Preset {
        switch (event.type, event.value) {
        case (.intake, let carbs):
            try Presets.validated(Preset(
                name: name, carbs: MealText.whole(carbs ?? 0), protein: event.protein, fat: event.fat, alcohol: event.alcohol
            ))
        case (.meal, let total?):
            try Presets.validated(Preset(name: name, carbs: MealText.whole(total)))
        default:
            throw EntryError.outOfRange
        }
    }

    /// Whether the record's figures are ones a preset may have, whatever it is named.
    static func allows(_ event: Event) -> Bool {
        (try? preset(from: event, name: "-")) != nil
    }

    /// The preset's range for carbohydrate (records 4.1); outside it the action is disabled.
    static func allows(_ total: Double?) -> Bool {
        total.map { (1...999).contains(MealText.whole($0)) } ?? false
    }
}
