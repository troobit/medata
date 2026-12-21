/// A count of tenths: of a unit of insulin, a gram per unit or a mmol/L. Every amount in the
/// calculation is one, so no term is made by binary floating point except the two sums over the
/// insulin curve (dosing 1.1). Written to JSON as its count.
public struct Tenths: Hashable, Comparable, Codable, Sendable {
    public var raw: Int

    public init(raw: Int) {
        self.raw = raw
    }

    public init(from decoder: any Decoder) throws {
        raw = try decoder.singleValueContainer().decode(Int.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }

    var negated: Tenths { Tenths(raw: -raw) }

    /// One decimal place, with a minus sign where negative: `11.3`, `−0.5`.
    public var text: String {
        "\(raw < 0 ? "−" : "")\(abs(raw) / 10).\(abs(raw) % 10)"
    }

    /// `5`, or `7.5` where it is not whole: a ratio on the insulin sheet's source line.
    var shortText: String {
        raw.isMultiple(of: 10) ? String(raw / 10) : text
    }

    public static func < (first: Tenths, second: Tenths) -> Bool {
        first.raw < second.raw
    }
}

/// n ÷ d to the nearest integer, half away from zero; d > 0.
func roundedQuotient(_ n: Int, _ d: Int) -> Int {
    (2 * n + (n < 0 ? -d : d)) / (2 * d)
}

/// A sum in units to tenths, half away from zero.
func tenths(_ units: Double) -> Tenths {
    Tenths(raw: Int((units * 10).rounded(.toNearestOrAwayFromZero)))
}

/// Non-negative tenths to whole units, half away from zero (1.2).
func wholeUnits(_ t: Tenths) -> Int {
    (t.raw + 5) / 10
}
