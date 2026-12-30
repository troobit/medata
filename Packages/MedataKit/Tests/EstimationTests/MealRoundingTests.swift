import Estimation
import Testing

/// The one rounding and the one sum, which a meal and a looked-up food both use (lookup 2.5).
struct MealRoundingTests {
    @Test(arguments: [(0.0, 0), (0.49, 0), (0.5, 1), (37.5, 38), (38.24, 38)])
    func wholeGramsRoundHalfUp(value: Double, whole: Int) {
        #expect(MealState.whole(value) == whole)
    }

    /// The figures are added as they are and only the result is rounded.
    @Test func aSumIsOfTheUnroundedValues() throws {
        #expect(MealState.whole(try #require(MealState.sum([0.4, 0.4]))) == 1)
        #expect(MealState.sum([nil, 2]) == 2)
        #expect(MealState.sum([]) == nil)
        #expect(MealState.sum([nil, nil]) == nil)
    }
}
