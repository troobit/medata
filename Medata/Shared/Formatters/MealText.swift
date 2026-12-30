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

    /// The line said of a recorded food (voice 2.1, 2.2): `Muffin, 160 g: 76 g carbohydrate, CoFID 2021`, with
    /// ` (usual serving)` after an amount the user did not say. `carbohydrate` is the stored figure. A
    /// source that gives no weight has `2 servings` in its place.
    static func spoken(_ match: FoodMatch, carbohydrate: Int) -> String {
        let usual = match.amount.map { $0.grams != nil && !$0.isStated } ?? false ? " (usual serving)" : ""
        return "\(named(match))\(usual): \(carbohydrate) g carbohydrate, \(match.source.name)"
    }

    /// One of several foods to choose from (voice 2.1): `Blueberry muffin, 110 g: 52 g`, or the name alone
    /// where its amount is still to be given.
    static func option(_ match: FoodMatch) -> String {
        named(match) + (match.carbohydrate.map { ": \(grams($0))" } ?? "")
    }

    /// `Muffin, 160 g`, or `Muffin, 2 servings` where the source gives no weight.
    private static func named(_ match: FoodMatch) -> String {
        guard let amount = match.amount else { return match.food }
        let said = amount.grams.map(grams) ?? "\(amount.servings.formatted()) \(amount.servings == 1 ? "serving" : "servings")"
        return "\(match.food), \(said)"
    }

    /// What a source says a food holds: `5 g per 100 g`.
    static func figure(_ figure: NutrientFigure) -> String {
        switch figure {
        case .per100Grams(let value): "\(value.formatted(.number.precision(.fractionLength(0...1)))) g per 100 g"
        case .perServing(let value): "\(grams(value)) per serving"
        }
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

    static func whole(_ value: Double) -> Int {
        Int(value.rounded())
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

extension Preset {
    /// The quick add a stored meal or intake makes (voice 9.1): an intake's figures, or the total a meal
    /// displays with no macros (records 4.7). Its name is the record's own, cut at the longest a preset
    /// may have, and empty where it has none. Nil for any other event, and for a meal whose total no preset may hold.
    nonisolated init?(_ event: Event) {
        guard let value = event.value else { return nil }
        let carbs = MealText.whole(value)
        switch event.type {
        case .intake:
            self.init(
                name: String((event.food ?? "").prefix(Presets.nameLimit)), carbs: carbs,
                protein: event.protein, fat: event.fat, alcohol: event.alcohol
            )
        case .meal where QuickAddName.allows(value):
            self.init(name: QuickAddName.make(event.foodNames), carbs: carbs)
        default:
            return nil
        }
    }
}
