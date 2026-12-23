import Foundation

/// The one conformance of `ConfidenceScoring`: the table of 6.2.
public struct StandardConfidence: ConfidenceScoring {
    public init() {}

    public func factors(scores: ClassScores, top: FoodMask, oblique: FoodMask?, volume: VolumeResult, capture: CaptureFacts) -> [ConfidenceFactor] {
        [
            ConfidenceFactor(name: ConfidenceFactor.segmentation, value: Self.segmentation(scores: scores, mask: top)),
            ConfidenceFactor(name: "view", value: Self.view(top: top, oblique: oblique, path: capture.path)),
            ConfidenceFactor(name: "scale", value: Self.scale(volume)),
            ConfidenceFactor(name: "surface", value: Self.surface(volume.surface)),
            ConfidenceFactor(name: "occlusion", value: capture.path == .oneView && volume.heightSteps >= Self.occlusionPairs ? 0.80 : 1.00),
            ConfidenceFactor(name: "tilt", value: cos(max(capture.tiltDeviationTop, capture.tiltDeviationOblique ?? 0) * .pi / 180)),
        ]
    }

    /// The pairs of height-step cells from which two foods are taken to meet at a step.
    static let occlusionPairs = 5

    /// The mean, over top-down pixels whose class is a list food, of the softmax probability of
    /// that class. A photo with no such pixel gives 0: the segmenter named no food.
    static func segmentation(scores: ClassScores, mask: FoodMask) -> Double {
        guard scores.size == mask.size else { return 0 }
        let count = mask.size.count
        var (sum, pixels) = (0.0, 0)
        scores.withScores { values in
            for (pixel, assigned) in mask.indices.enumerated() where FoodList.isListFood(Int(assigned)) {
                var highest = -Double.infinity
                for index in 0..<scores.classes {
                    highest = max(highest, Double(values[index * count + pixel]))
                }
                var total = 0.0
                for index in 0..<scores.classes {
                    total += exp(Double(values[index * count + pixel]) - highest)
                }
                sum += exp(Double(values[Int(assigned) * count + pixel]) - highest) / total
                pixels += 1
            }
        }
        return pixels > 0 ? sum / Double(pixels) : 0
    }

    /// In 2-view, 0.75 where a food of the top-down mask has no pixel in the oblique mask (4.6).
    /// Read from the masks, not the `topDownOnly` notes, because a liquid's note is its 4.7 one.
    static func view(top: FoodMask, oblique: FoodMask?, path: CapturePath) -> Double {
        switch path {
        case .oneView: return 0.90
        case .twoView:
            guard let oblique else { return 1.00 }
            let seen = Set(oblique.classes)
            return Set(top.classes).contains { FoodList.isFoodArea(Int($0)) && !seen.contains($0) } ? 0.75 : 1.00
        }
    }

    /// By the chosen method; a blend takes the lowest value among its methods.
    static func scale(_ volume: VolumeResult) -> Double {
        guard let chosen = volume.chosen else { return 0.35 }
        if let weights = volume.order.weights(ofBlend: chosen) {
            return weights.keys.map { scale(of: $0, coverage: volume.depthCoverage) }.min() ?? 0.35
        }
        return scale(of: chosen, coverage: volume.depthCoverage)
    }

    private static func scale(of method: MethodName, coverage: Double?) -> Double {
        switch method {
        case .depth, .fused, .scaled:
            let coverage = coverage ?? 0
            return if coverage >= 0.80 { 1.00 } else if coverage >= 0.50 { 0.70 } else { 0.35 }
        case .card: return 1.00
        case .stereo: return 0.70
        case .own: return 0.50
        default: return 0.35
        }
    }

    /// With usable depth, e^(−residual ÷ 5 mm); otherwise 0.80. Multiplied by 0.8 where the
    /// surrounding surface stood in for the resting one (4.3).
    static func surface(_ facts: SurfaceFacts?) -> Double {
        var value = 0.80
        if let facts, facts.source == "depth", let residual = facts.residual {
            value = exp(-residual / 5)
        }
        return facts?.kind == .surrounding ? value * 0.8 : value
    }
}
