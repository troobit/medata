import Estimation
import Foundation
import Records

/// The food database the app bundles, searched as the app searches it.
let bundledIndex: FoodIndex = {
    let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../Medata/Resources/FoodDatabase.json")
    // A test that cannot read the bundled file can say nothing.
    let database = try! FoodDatabase.load(try! Data(contentsOf: file))
    return FoodIndex(database.foods)
}()

/// A food with a source for each figure, as the database stores them.
func food(
    _ id: String = "test_food", name: String = "Test food", kind: FoodKind = .solid, carbohydrate: Double = 40,
    protein: Double = 5, fat: Double = 10, proteinSource: String = "Table, 1", fatSource: String = "Table, 1",
    density: Double = 0.5, serving: Serving? = nil, usual: Double? = nil
) -> Food {
    Food(
        id: id, name: name, kind: kind, density: Sourced(value: density, source: "density of Test"),
        energy: Sourced(value: 0, source: "Table, 1"), carbohydrate: Sourced(value: carbohydrate, source: "Table, 1"),
        protein: Sourced(value: protein, source: proteinSource), fat: Sourced(value: fat, source: fatSource),
        fibre: nil, serving: serving, usual: usual.map { Sourced(value: $0, source: "Portions, Test") }, calibration: [:]
    )
}

/// Quick adds over a store of their own, with the starting three removed.
final class QuickAdds {
    private let suite = "FoodLookupTests-\(UUID())"
    private let defaults: UserDefaults
    let presets: Presets

    init(_ saved: [Preset] = []) {
        defaults = UserDefaults(suiteName: suite)!
        presets = Presets(defaults: defaults)
        presets.all().forEach { presets.delete($0.id) }
        saved.forEach { try! presets.save($0) }
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
    }
}
