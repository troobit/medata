import Estimation
import Foundation

/// SplitMix64 (Steele, Lea and Flood, "Fast Splittable Pseudorandom Number Generators", 2014;
/// the constants are those of https://prng.di.unimi.it/splitmix64.c).
struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

/// The one-sided paired sign-flip permutation test of the order command (training 16.10, Q45).
enum SignFlip {
    /// The share of means at or below the observed one, counting the observed, where each
    /// difference is negated or not by the generator's next bit, `flips` times. The generator
    /// starts from seed 0, and the bits of each of its values are taken from the lowest.
    static func p(_ differences: [Double], flips: Int = 10_000) -> Double {
        // All of one size, so the sums compare as the means do.
        let observed = differences.reduce(0, +)
        var generator = SplitMix64(seed: 0)
        var (bits, left): (UInt64, Int) = (0, 0)
        var atOrBelow = 1
        for _ in 0..<flips {
            var sum = 0.0
            for difference in differences {
                if left == 0 { (bits, left) = (generator.next(), 64) }
                sum += bits & 1 == 1 ? -difference : difference
                bits >>= 1
                left -= 1
            }
            if sum <= observed { atOrBelow += 1 }
        }
        return Double(atOrBelow) / Double(flips + 1)
    }
}

/// One capture path's estimate order from the errors of its entries (training design, The estimate
/// order). It reads no corpus: `OrderBuild` gives it what each entry estimated for each capture.
enum OrderFit {
    /// The fewest captures two entries share before one can pass the other (16.10).
    static let leastShared = 30

    struct Evidence {
        /// The weighed carbohydrate of each capture, in grams.
        var truth: [UUID: Double] = [:]
        /// What each entry estimated for each capture it was scored on, by the entry's key:
        /// a method's name, or `remote:<model identifier>:<way>`.
        var estimates: [String: [UUID: Double]] = [:]
        /// The models `remote-score` has scored, by identifier.
        var remoteModels: [String] = []
    }

    /// An entry in its place, with its error as the benchmark works it out.
    struct EntryFigures {
        var entry: String
        var count: Int
        var meanAbsoluteError: Double?
        /// Half the width of the 95 % interval.
        var interval: Double?
    }

    struct PairTest {
        var lower: String
        var higher: String
        var shared: Int
        /// Of the lower entry's absolute error less the higher's.
        var meanDifference: Double?
        /// Nothing with fewer than 30 shared captures.
        var p: Double?
        var moved: Bool
    }

    struct Result {
        var order: PathOrder
        /// In the order's own order.
        var figures: [EntryFigures]
        /// In the order they were made.
        var pairs: [PairTest]
    }

    static func path(start: PathOrder?, evidence: Evidence, carried: [MethodName] = StandardVolume.table.map(\.name)) -> Result {
        let errors = evidence.estimates.mapValues { estimates in
            Dictionary(uniqueKeysWithValues: estimates.compactMap { capture, estimate in evidence.truth[capture].map { (capture, abs(estimate - $0)) } })
        }
        var entries = self.start(start, evidence: evidence, carried: carried)
        var pairs: [PairTest] = []
        // Each entry in its starting order climbs while it beats the entry directly above (Q45).
        for entry in entries.dropFirst() {
            while let place = entries.firstIndex(of: entry), place > 0 {
                let test = test(lower: entry.boundKey, higher: entries[place - 1].boundKey, errors)
                pairs.append(test)
                guard test.moved else { break }
                entries.swapAt(place, place - 1)
            }
        }
        let figures = entries.map { entry in
            let errors = (errors[entry.boundKey] ?? [:]).sorted { $0.key.uuidString < $1.key.uuidString }.map(\.value)
            let (mean, interval) = meanAndInterval(errors)
            return EntryFigures(entry: entry.boundKey, count: errors.count, meanAbsoluteError: mean, interval: interval)
        }
        return Result(order: PathOrder(entries: entries), figures: figures, pairs: pairs)
    }

    /// The previous order's entries that the build still has, then those it lacks: the methods in
    /// the method table's order, any further method by name, and the two entries of each remote model by identifier.
    private static func start(_ start: PathOrder?, evidence: Evidence, carried: [MethodName]) -> [OrderEntry] {
        let scored = evidence.estimates.keys.filter { !$0.hasPrefix("remote:") }.map { MethodName($0) }
        let methods = carried + scored.filter { !carried.contains($0) }.sorted { $0.rawValue < $1.rawValue }
        let remote = evidence.remoteModels.sorted().flatMap { model in [OrderEntry.remote(model, way: .whole), .remote(model, way: .named)] }
        let all = methods.map(OrderEntry.method) + remote
        let kept = (start ?? .default).entries.filter(all.contains)
        return kept + all.filter { !kept.contains($0) }
    }

    private static func test(lower: String, higher: String, _ errors: [String: [UUID: Double]]) -> PairTest {
        let (lowerErrors, higherErrors) = (errors[lower] ?? [:], errors[higher] ?? [:])
        // By the capture's identity, so the generator's bits meet the same differences on every run.
        let shared = lowerErrors.keys.filter { higherErrors[$0] != nil }.sorted { $0.uuidString < $1.uuidString }
        let differences = shared.map { lowerErrors[$0]! - higherErrors[$0]! }
        let mean = differences.isEmpty ? nil : differences.reduce(0, +) / Double(differences.count)
        guard shared.count >= leastShared else {
            return PairTest(lower: lower, higher: higher, shared: shared.count, meanDifference: mean, p: nil, moved: false)
        }
        let p = SignFlip.p(differences)
        return PairTest(lower: lower, higher: higher, shared: shared.count, meanDifference: mean, p: p, moved: p < 0.05)
    }

    /// As `Training`'s `ErrorFigures`: both absent with fewer than two errors.
    private static func meanAndInterval(_ errors: [Double]) -> (Double?, Double?) {
        guard errors.count >= 2 else { return (nil, nil) }
        let n = Double(errors.count)
        let mean = errors.reduce(0, +) / n
        let variance = errors.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / (n - 1)
        return (mean, 1.96 * variance.squareRoot() / n.squareRoot())
    }
}
