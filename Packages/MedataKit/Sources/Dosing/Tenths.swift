/// A whole number of tenths: of a unit of insulin, of a g/U ratio, of a mmol/L value. Every amount
/// inside the calculation is one, so no term is produced by binary floating point except the two
/// sums over the curve (dosing design, Arithmetic).
public struct Tenths: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public var raw: Int

    public init(raw: Int) {
        self.raw = raw
    }

    public static let zero = Tenths(raw: 0)

    /// The value to one decimal place, with a true minus sign: `12.0`, `−1.4`.
    public var description: String {
        "\(raw < 0 ? "−" : "")\(abs(raw) / 10).\(abs(raw) % 10)"
    }

    public static func < (a: Tenths, b: Tenths) -> Bool { a.raw < b.raw }
    public static func + (a: Tenths, b: Tenths) -> Tenths { Tenths(raw: a.raw + b.raw) }
    public static func - (a: Tenths, b: Tenths) -> Tenths { Tenths(raw: a.raw - b.raw) }

    // Stored as the bare count: `120`, not `{"raw":120}`.
    public init(from decoder: any Decoder) throws {
        raw = try decoder.singleValueContainer().decode(Int.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

/// `n ÷ d` to the nearest integer, half away from zero; `d > 0` (1.1).
public func roundedQuotient(_ n: Int, _ d: Int) -> Int {
    let quotient = (2 * abs(n) + d) / (2 * d)
    return n < 0 ? -quotient : quotient
}

/// A sum in units to tenths, half away from zero (1.1).
public func tenths(_ units: Double) -> Tenths {
    Tenths(raw: Int((units * 10).rounded(.toNearestOrAwayFromZero)))
}

/// Non-negative tenths to whole units, half away from zero (1.2).
public func wholeUnits(_ t: Tenths) -> Int {
    (t.raw + 5) / 10
}
