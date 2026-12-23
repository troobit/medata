/// What the review and meal detail show: a fold of the estimate and the corrections in order
/// (10.1, 11.3; estimation design, Meal state and corrections). It stores no totals, so a change
/// followed by its opposite gives the earlier figures, and the estimate in it never changes (8.6).
public struct MealState: Sendable {
    public let estimate: Estimate
    /// By number: the estimate's rows, then added ones.
    public private(set) var rows: [MealRow]
    /// `Portion eaten` in effect (10.9).
    public private(set) var fraction: Fraction
    let database: FoodDatabase

    /// The most grams an amount may be set to (10.8, Q19).
    public static let maximumGrams = 9999.0

    public init(estimate: Estimate, corrections: [Correction] = [], database: FoodDatabase) {
        self.estimate = estimate
        self.database = database
        fraction = .all
        rows = estimate.foods.map { food in
            let values = RowValues(
                name: food.name, food: food.food, amountAtAll: food.mass,
                carbohydratePerGram: Self.perGram(food.composition?.carbohydrate, food.carbohydrate, of: food.mass),
                fatPerGram: Self.perGram(food.composition?.fat, food.fat, of: food.mass)
            )
            // A row a remote model made without measurements has no estimate of the phone's to return to (12.8).
            return MealRow(
                number: food.number, estimated: food.origin == .remote ? nil : values, current: values, amountIsUsers: false,
                removed: false, added: false, setBy: .estimate, outline: nil
            )
        }
        for correction in corrections {
            apply(correction)
        }
    }

    /// A value per gram: from the composition used where the food has one, otherwise the value ÷
    /// the mass.
    private static func perGram(_ composed: Sourced<Double>?, _ value: Double?, of mass: Double?) -> Double? {
        if let composed { return Composition.perGram(composed) }
        guard let value, let mass, mass > 0 else { return nil }
        return value / mass
    }

    // MARK: The fold

    public mutating func apply(_ correction: Correction) {
        switch correction.change {
        case .food(let number, .listed(let key), _):
            guard let food = database.food(key) else { return }
            let mass = measuredMass(of: number, as: food)
            update(number) { Self.take(food, mass: mass, into: &$0, by: .user) }
        case .food(let number, .named(let name), _):
            update(number) { row in
                row.current.name = name
                row.setBy = .user
            }
        case .amount(let number, let grams):
            let fraction = fraction
            update(number) { row in
                row.current.amountAtAll = min(max(grams, 0), Self.maximumGrams) / fraction.value
                row.amountIsUsers = true
                row.setBy = .user
            }
        case .remove(let number):
            update(number) { $0.removed = true }
        case .restore(let number):
            update(number) { $0.removed = false }
        case .keepEstimate(let number):
            update(number) { row in
                guard let estimated = row.estimated else { return }
                row.current = estimated
                row.amountIsUsers = false
                row.setBy = .estimate
            }
        case .add(let number, let key, let grams):
            guard !rows.contains(where: { $0.number == number }) else { return }
            let food = database.food(key)
            let values = RowValues(
                name: food?.name ?? key, food: food?.id, amountAtAll: min(max(grams, 0), Self.maximumGrams) / fraction.value,
                carbohydratePerGram: food.map { Composition.perGram($0.carbohydrate) }, fatPerGram: food.map { Composition.perGram($0.fat) }
            )
            rows.append(MealRow(
                number: number, estimated: nil, current: values, amountIsUsers: true, removed: false, added: true, setBy: .user, outline: nil
            ))
        case .portion(let fraction):
            self.fraction = fraction
        case .remote(let application):
            apply(application)
        }
    }

    private mutating func update(_ number: Int, _ change: (inout MealRow) -> Void) {
        guard let index = rows.firstIndex(where: { $0.number == number }) else { return }
        change(&rows[index])
    }

    /// The rule of a change of food (10.5): the row takes the food's name and its values per gram,
    /// and, unless the user set the amount, `mass`, the measured mass as that food. A row with no
    /// measured volume keeps its amount.
    private static func take(_ food: Food, mass: Double?, into row: inout MealRow, by setBy: SetBy) {
        row.current.name = food.name
        row.current.food = food.id
        if !row.amountIsUsers, let mass {
            row.current.amountAtAll = mass
        }
        row.current.carbohydratePerGram = Composition.perGram(food.carbohydrate)
        row.current.fatPerGram = Composition.perGram(food.fat)
        row.setBy = setBy
    }

    /// The food's measured volume by the chosen method, calibrated with `food`'s factor for it, times
    /// `food`'s density.
    private func measuredMass(of number: Int, as food: Food) -> Double? {
        guard let estimated = estimate.foods.first(where: { $0.number == number }), let chosen = estimate.chosen,
              let order = estimate.order else { return nil }
        return estimated.volume(as: food, by: chosen, order: order).map { $0 * food.density.value }
    }

    /// One correction for a whole answer (12.4, 12.12). `whole`: each numbered row takes the model's
    /// name, closest food, grams and carbohydrate, and each further food becomes an added row with
    /// its outline. `named`: each numbered row with a closest food takes it by the rule of a change of
    /// food, and no row is added.
    private mutating func apply(_ application: RemoteApplication) {
        let setBy = SetBy.model(tag: application.tag)
        for answer in application.answer.foods {
            guard let number = answer.number else { continue }
            let closest = answer.closest.flatMap(database.food)
            switch application.way {
            case .whole:
                update(number) { row in
                    row.current = Self.values(of: answer, closest: closest)
                    row.amountIsUsers = false
                    row.setBy = setBy
                }
            case .named:
                guard let closest else { continue }
                let mass = measuredMass(of: number, as: closest)
                update(number) { Self.take(closest, mass: mass, into: &$0, by: setBy) }
            }
        }
        guard application.way == .whole else { return }
        for answer in application.answer.added {
            rows.append(MealRow(
                number: nextNumber, estimated: nil, current: Self.values(of: answer, closest: answer.closest.flatMap(database.food)),
                amountIsUsers: false, removed: false, added: true, setBy: setBy, outline: answer.outline
            ))
        }
    }

    /// A model's food: its grams, its carbohydrate per gram, and the fat per gram of its closest food
    /// or none (5.8).
    private static func values(of answer: RemoteFood, closest: Food?) -> RowValues {
        RowValues(
            name: answer.name, food: closest?.id, amountAtAll: answer.grams,
            carbohydratePerGram: answer.grams > 0 ? answer.carbohydrate / answer.grams : nil,
            fatPerGram: closest.map { Composition.perGram($0.fat) }
        )
    }

    // MARK: Derived values

    /// The number an added row takes.
    public var nextNumber: Int {
        (rows.map(\.number).max() ?? 0) + 1
    }

    /// `Add a food`: a new row of `food` at one serving, or 100 g where it has none (10.12).
    public func addition(of food: Food) -> Change {
        .add(row: nextNumber, food: food.id, grams: food.serving?.grams ?? 100)
    }

    /// The grams a row's stepper moves by: its food's serving step, or 10 g (10.8, 12.5).
    public func stepGrams(of row: MealRow) -> Double {
        guard let serving = row.current.food.flatMap(database.food)?.serving else { return 10 }
        return serving.step * serving.grams
    }

    /// The carbohydrate total, the plate mass of the foods in it, and the fat total, over the rows
    /// not removed (5.7, 5.8).
    public var totals: Totals {
        var totals = Totals(carbohydrate: nil, mass: nil, fat: nil)
        for row in rows where !row.removed {
            if let carbohydrate = row.carbohydrate(fraction), let amount = row.amount(fraction) {
                totals.carbohydrate = (totals.carbohydrate ?? 0) + carbohydrate
                totals.mass = (totals.mass ?? 0) + amount
            }
            if let fat = row.fat(fraction) {
                totals.fat = (totals.fat ?? 0) + fat
            }
        }
        return totals
    }

    /// The carbohydrate total of the estimate with no corrections (11.1).
    public var estimatedTotal: Double? {
        MealState(estimate: estimate, database: database).totals.carbohydrate
    }

    /// A correction by the user is in effect (11.5): a fraction other than `All`, a row removed, a row
    /// the user set whose name or whole grams differ from the estimate's, or a food the user added
    /// and has not removed. A model's row the user removed counts; one the model set does not. A row
    /// a model made without measurements has no estimate to differ from: any change by the user counts.
    public var corrected: Bool {
        fraction != .all || rows.contains { row in
            if row.added { return row.setBy == .user ? !row.removed : row.removed }
            guard let estimated = row.estimated else { return row.removed || row.setBy == .user }
            return row.removed || (row.setBy == .user
                && (row.current.name != estimated.name || Self.whole(row.current.amountAtAll) != Self.whole(estimated.amountAtAll)))
        }
    }

    /// The tag after a row's name (12.11): a row a model set whose name, whole grams or whole grams of
    /// carbohydrate differ from the on-device row's, or one a model added.
    public func tag(of row: MealRow) -> String? {
        guard case .model(let tag) = row.setBy else { return nil }
        guard let estimated = row.estimated else { return tag }
        let same = row.current.name == estimated.name
            && Self.whole(row.current.amountAtAll) == Self.whole(estimated.amountAtAll)
            && Self.whole(row.current.carbohydrateAtAll) == Self.whole(estimated.carbohydrateAtAll)
        return same ? nil : tag
    }

    /// The meal's model tag: the first row's that has one (11.5).
    public var modelTag: String? {
        rows.lazy.compactMap(tag(of:)).first
    }

    /// What follows a row's name and amount (10.8, 10.12, 12.11).
    public func caption(of row: MealRow) -> RowCaption {
        let estimated = Self.whole(row.estimated?.amountAtAll)
        let shown = Self.whole(row.amount(fraction))
        return RowCaption(estimatedGrams: estimated != nil && estimated != shown ? estimated : nil, added: row.added, tag: tag(of: row))
    }

    /// Grams as shown: to the nearest whole number (5.2).
    static func whole(_ grams: Double?) -> Int? {
        grams.map { Int($0.rounded()) }
    }
}

/// Who last set a row's name or amount.
public enum SetBy: Sendable, Equatable {
    case estimate, user
    case model(tag: String)
}

/// A row's name and the values its figures come from.
public struct RowValues: Sendable, Equatable {
    public var name: String
    /// The list food that gives its serving, kind and fat, where there is one.
    public var food: String?
    /// Grams at `All`; absent for `Unknown food` with no food chosen.
    public var amountAtAll: Double?
    public var carbohydratePerGram: Double?
    public var fatPerGram: Double?

    public init(name: String, food: String?, amountAtAll: Double?, carbohydratePerGram: Double?, fatPerGram: Double?) {
        self.name = name
        self.food = food
        self.amountAtAll = amountAtAll
        self.carbohydratePerGram = carbohydratePerGram
        self.fatPerGram = fatPerGram
    }

    /// Carbohydrate grams at `All`.
    var carbohydrateAtAll: Double? {
        guard let amountAtAll, let carbohydratePerGram else { return nil }
        return amountAtAll * carbohydratePerGram
    }
}

/// One food row of a meal.
public struct MealRow: Sendable, Equatable {
    public var number: Int
    /// The row as estimated; absent on an added row.
    public var estimated: RowValues?
    public var current: RowValues
    /// The user set the amount; a change of food keeps it (10.5).
    public var amountIsUsers: Bool
    public var removed: Bool
    public var added: Bool
    public var setBy: SetBy
    /// A food a remote model added: its outline in the photo's unit square (12.12).
    public var outline: [OutlinePoint]?

    /// The amount shown: grams at `All` × the fraction.
    public func amount(_ fraction: Fraction) -> Double? {
        current.amountAtAll.map { $0 * fraction.value }
    }

    public func carbohydrate(_ fraction: Fraction) -> Double? {
        guard let amount = amount(fraction), let perGram = current.carbohydratePerGram else { return nil }
        return amount * perGram
    }

    public func fat(_ fraction: Fraction) -> Double? {
        guard let amount = amount(fraction), let perGram = current.fatPerGram else { return nil }
        return amount * perGram
    }
}

/// The caption beneath a row's name.
public struct RowCaption: Sendable, Equatable {
    /// `estimated N g`, where the amount shown differs from the estimate's in whole grams.
    public var estimatedGrams: Int?
    /// `added`.
    public var added: Bool
    /// The model's tag.
    public var tag: String?

    public init(estimatedGrams: Int?, added: Bool, tag: String?) {
        self.estimatedGrams = estimatedGrams
        self.added = added
        self.tag = tag
    }
}
