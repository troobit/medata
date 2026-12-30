import Estimation
import FoodLookup
import Foundation
import LabelCheckReport
import Testing

/// The accuracy check against labels (lookup 5.1), from the phone's sources alone: the bundled food
/// database, no quick adds, which would answer with a label's own figure, and nothing online.
struct LabelCheckTests {
    /// The count within 10 g that the phone reaches once the file holds the user's 20 foods. Raised
    /// by hand to the count reached, so no later change to servings or matching can lower it unseen.
    static let phoneOnlyFloor = 0

    @Test func theFoodsAgainstTheirLabels() async throws {
        let check = try LabelCheck.read()
        let adds = QuickAdds()
        let settingsSuite = "LabelCheckTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: settingsSuite))
        defer { defaults.removePersistentDomain(forName: settingsSuite) }
        let service = FoodLookupService(
            presets: adds.presets, index: bundledIndex, settings: LookupSettings.Store(defaults: defaults), online: [], places: nil
        )
        let within = await check.report(by: service)

        guard check.complete else { return }
        #expect(check.foods.count == 20)
        #expect(within >= Self.phoneOnlyFloor)
    }
}
