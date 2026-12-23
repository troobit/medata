import Foundation

/// What a surface shows of a meal: a fold of the estimate and its corrections in order. It
/// stores no totals, so a change followed by its opposite gives the earlier figures (11.3).
public struct MealState: Sendable, Equatable {
    /// Who last set a row's name or amount.
    public enum SetBy: Sendable, Equatable {
        case estimate, user
        case model(tag: String)
    }

    /// What a row shows and is worked out from; also what `Keep` returns it to.
    public struct Values: Sendable, Equatable {
        public var name: String
        /// The food in the database, by its identifier, that gives the row's serving, kind and fat.
        public var food: String?
        /// Grams at `All`; absent for `Unknown food` with no food chosen.
        public var amountAtAll: Double?
        /// What the amount is multiplied by; absent where the row has no value.
        public var carbohydratePerGram: Double?
        public var fatPerGram: Double?
    }

    public struct Row: Sendable, Equatable, Identifiable {
        public var number: Int
        /// The row as estimated on the device; absent on a row that was not.
        public var estimated: Values?
        public var current: Values
        public var kind: VolumeFood.Kind
        /// Measured cm³ as estimated, which an `Unknown food` row shows.
        public var volume: Double?
        /// The user set the amount, so a change of food keeps it (10.5).
        public var amountIsUsers = false
        public var removed = false
        public var added = false
        public var setBy = SetBy.estimate
        /// For a food only a remote model outlined: its outline in the photo's unit square.
        public var outline: [PixelPoint]?

        public var id: Int { number }
        public var name: String { current.name }
        public var food: String? { current.food }

        /// The kind of food the row can be changed to: its own, or any for `Unknown food` (10.3).
        public var foodKind: FoodKind? {
            switch kind {
            case .solid: .solid
            case .liquid: .liquid
            case .unknown: nil
            }
        }

        /// What the stepper changes the amount by, in grams: the food's serving step, or 10 g (10.8).
        public func step(in database: FoodDatabase) -> Double {
            food.flatMap(database.food)?.serving.map { $0.step * $0.gramsPerUnit } ?? 10
        }

        init(_ food: EstimatedFood) {
            var values = Values(name: food.name, food: food.food, amountAtAll: food.mass)
            if let composition = food.composition {
                values.carbohydratePerGram = composition.carbohydrate.value / 100
                values.fatPerGram = composition.fat.value / 100
            } else if let mass = food.mass, mass > 0 {
                values.carbohydratePerGram = food.carbohydrate.map { $0 / mass }
                values.fatPerGram = food.fat.map { $0 / mass }
            }
            // A row a remote model made after a refusal has no on-device values to return to (12.8).
            self.init(number: food.number, estimated: food.origin == .device ? values : nil, current: values, kind: food.kind, volume: food.volume)
        }

        init(number: Int, estimated: Values?, current: Values, kind: VolumeFood.Kind, volume: Double?) {
            self.number = number
            self.estimated = estimated
            self.current = current
            self.kind = kind
            self.volume = volume
        }
    }

    /// What a row shows beneath its name (10.8, 10.12, 12.11).
    public struct Caption: Sendable, Equatable {
        /// The estimate's whole grams, where the row's differ from them.
        public var estimatedGrams: Int?
        public var added: Bool
        /// The model tag, while the row is as a remote model set it.
        public var tag: String?
    }

    public let estimate: Estimate
    /// In numbered order, added rows after the estimate's.
    public private(set) var rows: [Row]
    /// The fraction in effect (10.9).
    public private(set) var fraction = Fraction.all

    /// The gram editor's range (10.8).
    public static let amountRange = 0.0...9999.0

    public init(estimate: Estimate, corrections: [Correction] = [], database: FoodDatabase) {
        self.estimate = estimate
        rows = estimate.foods.map(Row.init)
        let calibrated = estimate.calibrated
        for correction in corrections {
            apply(correction.change, database: database, calibrated: calibrated)
        }
    }

    // MARK: derived

    /// A row's grams as shown: its amount at `All` × the fraction in effect.
    public func amount(of row: Row) -> Double? {
        row.current.amountAtAll.map { $0 * fraction.value }
    }

    public func carbohydrate(of row: Row) -> Double? {
        Self.product(amount(of: row), row.current.carbohydratePerGram)
    }

    public func fat(of row: Row) -> Double? {
        Self.product(amount(of: row), row.current.fatPerGram)
    }

    /// The sums over rows not removed that have the value; each absent when no row has it (5.7, 5.8).
    /// Plate mass is over the rows the carbohydrate total counts.
    public var totals: Totals {
        var totals = Totals()
        for row in rows where !row.removed {
            let carbohydrate = carbohydrate(of: row)
            totals.carbohydrate = Self.sum(totals.carbohydrate, carbohydrate)
            totals.plateMass = Self.sum(totals.plateMass, carbohydrate == nil ? nil : amount(of: row))
            totals.fat = Self.sum(totals.fat, fat(of: row))
        }
        return totals
    }

    /// The carbohydrate total of the estimate with no corrections (11.1).
    public var estimatedTotal: Double? {
        var total: Double?
        for row in estimate.foods.map(Row.init) {
            total = Self.sum(total, Self.product(row.current.amountAtAll, row.current.carbohydratePerGram))
        }
        return total
    }

    /// A correction by the user is in effect (11.5). A food the user added counts while it stays;
    /// one a model added, which always has an outline, once the user has changed or removed it. An
    /// amount the user set counts while it stands, whoever named the food after it.
    public var corrected: Bool {
        fraction != .all || rows.contains { row in
            if row.added { return row.outline == nil ? !row.removed : row.removed || row.setBy == .user }
            return row.removed || (row.setBy == .user && Self.differs(row, carbohydrate: false))
                || (row.amountIsUsers && Self.grams(row.current) != row.estimated.flatMap(Self.grams))
        }
    }

    /// The tag of the first row that is as a remote model set it (11.5, 12.11).
    public var modelTag: String? {
        rows.lazy.compactMap(Self.tag).first
    }

    public func caption(of row: Row) -> Caption {
        let grams = amount(of: row).map(Self.whole)
        let estimated = row.estimated?.amountAtAll.map(Self.whole)
        return Caption(estimatedGrams: estimated != grams ? estimated : nil, added: row.added, tag: Self.tag(of: row))
    }

    /// The number a row added next takes.
    public var nextRowNumber: Int {
        (rows.map(\.number).max() ?? 0) + 1
    }

    /// What an added food starts at: one serving, or 100 g where it has none (10.12).
    public static func startingGrams(of food: Food) -> Double {
        food.serving?.gramsPerUnit ?? 100
    }

    /// The tag on a row a model set, unless its name, whole grams and whole grams of
    /// carbohydrate all equal the on-device row's. A row the user has since changed or reverted
    /// is no longer set by the model.
    private static func tag(of row: Row) -> String? {
        guard case .model(let tag) = row.setBy, differs(row, carbohydrate: true) else { return nil }
        return tag
    }

    /// Whether a row differs from the on-device row in name or whole grams and, where asked, in
    /// whole grams of carbohydrate. An added row has no on-device row to equal.
    private static func differs(_ row: Row, carbohydrate: Bool) -> Bool {
        guard let estimated = row.estimated else { return true }
        func carbs(_ values: Values) -> Int? { product(values.amountAtAll, values.carbohydratePerGram).map(whole) }
        return row.current.name != estimated.name || grams(row.current) != grams(estimated)
            || (carbohydrate && carbs(row.current) != carbs(estimated))
    }

    private static func grams(_ values: Values) -> Int? { values.amountAtAll.map(whole) }

    private static func whole(_ value: Double) -> Int { Int(value.rounded()) }

    private static func product(_ a: Double?, _ b: Double?) -> Double? {
        if let a, let b { a * b } else { nil }
    }

    private static func sum(_ total: Double?, _ value: Double?) -> Double? {
        guard let value else { return total }
        return (total ?? 0) + value
    }

    // MARK: the fold

    private mutating func apply(_ change: Change, database: FoodDatabase, calibrated: Calibrated) {
        switch change {
        case .food(let number, .listed(let key), _):
            guard let index = index(number), let food = database.food(key) else { return }
            setFood(at: index, to: food, by: .user, calibrated: calibrated)
        case .food(let number, .named(let name), _):
            guard let index = index(number) else { return }
            rows[index].current.name = name
            rows[index].setBy = .user
        case .amount(let number, let grams):
            // A row with no amount has no amount controls (10.11).
            guard let index = index(number), rows[index].current.amountAtAll != nil else { return }
            rows[index].current.amountAtAll = Self.clamped(grams) / fraction.value
            rows[index].amountIsUsers = true
            rows[index].setBy = .user
        case .remove(let number):
            index(number).map { rows[$0].removed = true }
        case .restore(let number):
            index(number).map { rows[$0].removed = false }
        case .keepEstimate(let number):
            guard let index = index(number), let estimated = rows[index].estimated else { return }
            rows[index].current = estimated
            rows[index].amountIsUsers = false
            rows[index].setBy = .estimate
        case .add(let number, let key, let grams):
            guard index(number) == nil, let food = database.food(key) else { return }
            var row = Row(number: number, estimated: nil, current: Self.values(of: food, grams: Self.clamped(grams) / fraction.value), kind: Self.kind(food), volume: nil)
            row.added = true
            row.amountIsUsers = true
            row.setBy = .user
            rows.append(row)
        case .portion(let fraction):
            self.fraction = fraction
        case .remote(let application):
            apply(application, database: database, calibrated: calibrated)
        }
    }

    /// The rule of a change of food (10.5): the row takes the food's name and per-gram values,
    /// and its amount is worked out again from the measured volume with the food's factor for
    /// the chosen method and its density, unless the user set the amount.
    private mutating func setFood(at index: Int, to food: Food, by setter: SetBy, calibrated: Calibrated) {
        var values = Self.values(of: food, grams: rows[index].current.amountAtAll)
        if !rows[index].amountIsUsers, let method = estimate.chosenMethod,
           let volume = calibrated.volume(food: food, number: rows[index].number, method: method) {
            values.amountAtAll = volume * food.density.value
        }
        rows[index].current = values
        rows[index].setBy = setter
    }

    private mutating func apply(_ application: RemoteApplication, database: FoodDatabase, calibrated: Calibrated) {
        let setter = SetBy.model(tag: application.tag)
        switch application.way {
        case .named:
            // Each numbered food with a closest list food takes it; nothing else changes and no row is added.
            for answer in application.foods {
                guard let number = answer.number, let index = index(number), let food = answer.closest.flatMap(database.food) else { continue }
                setFood(at: index, to: food, by: setter, calibrated: calibrated)
            }
        case .whole:
            for answer in application.foods {
                guard let number = answer.number, let index = index(number) else { continue }
                rows[index].current = Self.values(of: answer, database: database)
                rows[index].amountIsUsers = false
                rows[index].setBy = setter
                rows[index].outline = answer.outline
            }
            for answer in application.added {
                let closest = answer.closest.flatMap(database.food)
                var row = Row(
                    number: nextRowNumber, estimated: nil, current: Self.values(of: answer, database: database),
                    kind: closest.map(Self.kind) ?? .unknown, volume: nil
                )
                row.added = true
                row.setBy = setter
                row.outline = answer.outline
                rows.append(row)
            }
        }
    }

    private func index(_ number: Int) -> Int? {
        rows.firstIndex { $0.number == number }
    }

    private static func clamped(_ grams: Double) -> Double {
        min(amountRange.upperBound, max(amountRange.lowerBound, grams))
    }

    private static func kind(_ food: Food) -> VolumeFood.Kind {
        food.kind == .solid ? .solid : .liquid
    }

    private static func values(of food: Food, grams: Double?) -> Values {
        Values(
            name: food.name, food: food.id, amountAtAll: grams,
            carbohydratePerGram: food.carbohydrate.value / 100, fatPerGram: food.fat.value / 100
        )
    }

    /// A food as a remote model gave it whole: its carbohydrate per gram is the answer's, and its
    /// fat per gram its closest list food's, or none (5.8).
    private static func values(of answer: RemoteFood, database: FoodDatabase) -> Values {
        Values(
            name: answer.name, food: answer.closest, amountAtAll: answer.grams,
            carbohydratePerGram: answer.grams > 0 ? answer.carbohydrate / answer.grams : 0,
            fatPerGram: answer.closest.flatMap(database.food).map { $0.fat.value / 100 }
        )
    }
}
