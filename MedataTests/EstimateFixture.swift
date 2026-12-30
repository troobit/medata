@testable import Estimation

extension Estimate {
    /// An estimate of these foods by key, `Unknown food` for nil, each with 80 g and 20 g of carbohydrate. The mask is
    /// drawn in `rows`: a digit is the number of the food at that pixel, and a full stop none. A photo pixel is a tenth of one.
    static func fixture(_ foods: [String?], rows: [String] = ["."], database: FoodDatabase) -> Estimate {
        let size = PixelSize(width: rows[0].count, height: rows.count)
        let photo = PixelSize(width: size.width * 10, height: size.height * 10)
        let classes = rows.joined().map { pixel in
            pixel.wholeNumberValue.map { foods[$0 - 1].flatMap(FoodList.index) ?? FoodList.unknownFood } ?? FoodList.background
        }
        let estimated = foods.enumerated().map { index, key in
            EstimatedFood(
                number: index + 1, origin: .device, food: key, name: key.flatMap(database.food)?.name ?? FoodList.unknownFoodName,
                kind: key == nil ? .unknown : .solid, volume: 100, mass: key == nil ? nil : 80, carbohydrate: key == nil ? nil : 20,
                protein: nil, fat: nil, fibre: nil, energy: nil, composition: nil, note: nil, methods: [], others: []
            )
        }
        return Estimate(
            path: .oneView, foods: estimated, chosenMethod: .depth, order: .default, totals: Totals(), confidence: nil, tier: nil, tierBound: nil,
            segmentationFactor: nil, geometryFactor: nil, factors: [], tiltDeviationTop: 0, tiltDeviationOblique: nil, surface: nil,
            depthCoverage: nil, depthScaleFactor: nil, ownScale: nil, ownScaleReliability: nil, stereoPoints: nil, degraded: nil,
            unsupportedLiquid: false, stub: true, models: [], foodListVersion: "", foodDatabaseEdition: "", buildStamp: "",
            segmenterInputSide: 1, photoSize: photo, top: FoodMask(size: size, photo: photo, classes: classes.map { UInt8($0) }), oblique: nil
        )
    }
}
