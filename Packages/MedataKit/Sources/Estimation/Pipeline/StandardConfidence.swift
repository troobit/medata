import Foundation

/// The one conformance of `ConfidenceScoring`: the factors of the table of 6.2 (estimation design,
/// Confidence).
public struct StandardConfidence: ConfidenceScoring {
    public init() {}

    public func factors(path: CapturePath, scores: ClassScores, mask: FoodMask, volume: VolumeResult, tilt: TiltDeviations) -> ConfidenceFactors {
        ConfidenceFactors(
            segmentation: Self.segmentation(scores: scores, mask: mask),
            view: Self.view(path: path, notes: volume.foodNotes),
            scale: volume.chosen.map { Self.scale($0, order: volume.order, coverage: volume.depthCoverage) } ?? Self.otherScale,
            surface: Self.surface(volume.surface),
            occlusion: path == .oneView && volume.heightSteps >= Self.heightStepsForOcclusion ? 0.80 : 1.00,
            tilt: cos(tilt.largest * .pi / 180)
        )
    }

    /// The mean, over top-down pixels whose class is a food of the list, of the softmax probability
    /// of that class; 0 where no pixel is one.
    static func segmentation(scores: ClassScores, mask: FoodMask) -> Double {
        let count = scores.size.count
        let values = scores.values
        var (sum, pixels) = (0.0, 0)
        for pixel in 0..<count {
            let assigned = Int(mask.classes[pixel])
            guard assigned < FoodList.keys.count else { continue }
            let score = Double(values[assigned * count + pixel])
            // 1 ÷ Σ e^(s_k − s_assigned) is the assigned class's softmax probability.
            var total = 0.0
            for index in 0..<scores.classCount {
                total += exp(Double(values[index * count + pixel]) - score)
            }
            sum += 1 / total
            pixels += 1
        }
        return pixels > 0 ? sum / Double(pixels) : 0
    }

    static func view(path: CapturePath, notes: [Int: FoodNote]) -> Double {
        switch path {
        case .oneView: 0.90
        case .twoView: notes.values.contains(.topDownOnly) ? 0.75 : 1.00
        }
    }

    /// A method outside the table of 6.2 (4.23).
    static let otherScale = 0.35

    /// By the chosen method; a blend takes the lowest of its methods'.
    static func scale(_ method: MethodName, order: PathOrder, coverage: Double?) -> Double {
        if let weights = order.blend(method) {
            return weights.map { scale($0.method, order: order, coverage: coverage) }.min() ?? otherScale
        }
        switch method {
        case .depth, .fused, .scaled:
            switch coverage ?? 0 {
            case 0.80...: return 1.00
            case 0.50...: return 0.70
            default: return 0.35
            }
        case .card: return 1.00
        case .stereo: return 0.70
        case .own: return 0.50
        default: return otherScale
        }
    }

    /// With usable depth, where the surface was found in depth, e^(−residual ÷ 5 mm); otherwise 0.80.
    /// Multiplied by 0.8 where the surroundings stood in for the resting surface (4.3, Q15).
    static func surface(_ facts: SurfaceFacts?) -> Double {
        guard let facts else { return 0.80 }
        let fit: Double = if facts.source == RestingSurface.Source.depth.rawValue, let residual = facts.residual {
            exp(-residual / 5)
        } else {
            0.80
        }
        return facts.kind == .surrounding ? fit * 0.8 : fit
    }

    /// Pairs of edge-adjacent cells of different foods more than 10 mm apart (Q47).
    static let heightStepsForOcclusion = 5
}
