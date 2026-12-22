import Estimation
import Foundation
import Records

/// How the review and meal detail write a meal's figures (estimation 5.2, 9.1, 9.4, 9.5, 10.8,
/// 11.1; copy from `visual/pages/meal-review.md`). Values are stored unrounded; this is the one
/// place they are rounded: grams and cm³ to the nearest whole number, servings to the nearest half.
nonisolated enum MealFormat {
    /// To the nearest whole number, a half away from zero.
    static func whole(_ value: Double) -> Int {
        Int(value.rounded())
    }

    /// `180 g`.
    static func grams(_ grams: Double) -> String {
        "\(whole(grams)) g"
    }

    /// `90 cm³`.
    static func volume(_ cubicCentimetres: Double) -> String {
        "\(whole(cubicCentimetres)) cm³"
    }

    /// A row's carbohydrate: `48 g carbs`.
    static func carbohydrate(_ grams: Double) -> String {
        "\(whole(grams)) g carbs"
    }

    /// The meal's total: `47 g carbs`.
    static func total(_ grams: Double) -> String {
        carbohydrate(grams)
    }

    /// A row's amount: servings to the nearest half unit, then grams (`≈ 2 potatoes · 180 g`), or
    /// grams alone where the food has no serving (9.4).
    static func amount(_ grams: Double, serving: Serving?) -> String {
        guard let serving, serving.grams > 0 else { return self.grams(grams) }
        let halves = Int((grams / serving.grams * 2).rounded())
        let count = switch (halves / 2, halves % 2) {
        case (0, 1): "½"
        case (let units, 1): "\(units)½"
        case (let units, _): "\(units)"
        }
        let unit = halves == 1 || halves == 2 ? serving.unit : serving.plural
        return "≈ \(count) \(unit) · \(self.grams(grams))"
    }

    /// `≈ 214 g on plate`, followed by ` · 12 g fat` while the meal has a fat total (9.1, 5.8).
    static func massLine(mass: Double, fat: Double?) -> String {
        let plate = "≈ \(grams(mass)) on plate"
        guard let fat else { return plate }
        return "\(plate) · \(grams(fat)) fat"
    }

    /// `Record 47 g`, or `Record` while the meal has no total (9.5).
    static func recordLabel(total: Double?) -> String {
        total.map { "Record \(grams($0))" } ?? "Record"
    }

    /// Beneath a row whose amount differs from the estimate's, and beneath meal detail's total (10.8, 11.1).
    static func estimated(_ grams: Int) -> String {
        "estimated \(grams) g"
    }

    /// Meal detail's capture line: the path, the chosen method where there is one, and the meal's
    /// date and time (`1-VIEW · depth · 25 Aug 2026, 14:32`; 11.1, Q37).
    static func captureLine(path: CapturePath, method: String?, time: Date, zone: TimeZone = .current) -> String {
        let name = switch path {
        case .oneView: "1-VIEW"
        case .twoView: "2-VIEW"
        }
        return ([name] + [method].compactMap { $0 } + [EventText.dateTime(time, zone: zone)]).joined(separator: " · ")
    }
}

/// `Save as quick-add` (10.14): the preset's name and amount.
nonisolated enum QuickAddName {
    /// The first two foods' names joined by ` + `, then ` +N` for N further foods, each name cut at
    /// its first comma.
    static func make(_ names: [String]) -> String {
        let cut = names.map { name in
            String(name.prefix { $0 != "," }).trimmingCharacters(in: .whitespaces)
        }
        let first = cut.prefix(2).joined(separator: " + ")
        return cut.count > 2 ? "\(first) +\(cut.count - 2)" : first
    }

    /// The total shown, in whole grams, where a preset can hold it: 1 to 999 g (records 4.1, 4.7).
    /// Nil disables `Save as quick-add`.
    static func carbs(_ total: Double?) -> Int? {
        guard let total else { return nil }
        let grams = MealFormat.whole(total)
        return 1...999 ~= grams ? grams : nil
    }
}
