/// A number typed from the right against fixed decimal places, so `1`, `2`, `1` at one decimal
/// reads `12.1` (2.3–2.5). Values and the maximum are counts of the smallest unit: tenths at one
/// decimal. Minimums are not checked here but by `HandEntry`, so the save control and not the
/// keystroke reflects them (2.6).
public struct NumberEntry: Equatable, Sendable {
    public let decimals: Int
    public let maximum: Int
    /// Nil while empty; a typed `0` is 0 (2.3, 3.2).
    public private(set) var scaled: Int?
    /// True while a value the field opened with is untouched: the first digit replaces it and the
    /// first delete empties the field (2.4).
    private var replacesOpening: Bool

    public init(decimals: Int, maximum: Int, prefilled: Int? = nil) {
        self.decimals = decimals
        self.maximum = maximum
        scaled = prefilled
        replacesOpening = prefilled != nil
    }

    /// Appends `digit` (0 to 9) on the right. A digit that would take the value above the maximum
    /// changes nothing (2.5).
    public mutating func type(_ digit: Int) {
        precondition((0 ... 9).contains(digit), "a key of the number pad")
        let base = replacesOpening ? 0 : scaled ?? 0
        let (shifted, overflow) = base.multipliedReportingOverflow(by: 10)
        guard !overflow, shifted + digit <= maximum else { return }
        scaled = shifted + digit
        replacesOpening = false
    }

    /// Removes the rightmost digit; removing the last leaves the field empty (2.3).
    public mutating func delete() {
        if replacesOpening || (scaled ?? 0) < 10 {
            scaled = nil
        } else {
            scaled = scaled.map { $0 / 10 }
        }
        replacesOpening = false
    }

    /// The value with its decimal point: `12.1`, `0.5`, `0`, or empty.
    public var text: String {
        guard let scaled else { return "" }
        guard decimals > 0 else { return String(scaled) }
        let unit = Self.power(decimals)
        let fraction = String(scaled % unit)
        return "\(scaled / unit).\(String(repeating: "0", count: decimals - fraction.count))\(fraction)"
    }

    /// The value in whole units, as `12.1`.
    public var value: Double? {
        scaled.map { Double($0) / Double(Self.power(decimals)) }
    }

    private static func power(_ decimals: Int) -> Int {
        (0 ..< decimals).reduce(1) { result, _ in result * 10 }
    }
}
