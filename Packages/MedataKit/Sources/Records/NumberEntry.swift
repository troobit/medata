/// A number typed digit by digit from the right against fixed decimal places, so `1`, `2`, `1`
/// at one decimal reads `12.1` (records 2.3–2.5). The maximum and the value are in the smallest
/// unit: tenths for one decimal. Minimums are `HandEntry`'s to check, not the field's (2.6).
public struct NumberEntry: Equatable, Sendable {
    public let decimals: Int
    public let maximum: Int
    /// Nil while the field is empty, which is not the same as a typed `0`.
    public private(set) var scaled: Int?
    /// True while the field holds the value it opened with and no key has changed it (2.4).
    private var untouched: Bool

    public init(decimals: Int, maximum: Int, prefilled: Int? = nil) {
        self.decimals = decimals
        self.maximum = maximum
        scaled = prefilled
        untouched = prefilled != nil
    }

    /// A digit key. The first digit replaces a prefilled value (2.4); a digit that would take the
    /// value above the maximum changes nothing (2.5), as does anything but 0 to 9.
    public mutating func type(_ digit: Int) {
        guard 0...9 ~= digit else { return }
        let (shifted, overflow) = (untouched ? 0 : scaled ?? 0).multipliedReportingOverflow(by: 10)
        guard !overflow, shifted <= maximum - digit else { return }
        scaled = shifted + digit
        untouched = false
    }

    /// The delete key: drops the rightmost digit, and the last digit leaves the field empty. The
    /// first delete empties a prefilled value (2.4).
    public mutating func delete() {
        guard let value = scaled else { return }
        scaled = untouched || value < 10 ? nil : value / 10
        untouched = false
    }

    /// `12.1`, `0`, or nothing for an empty field.
    public var text: String {
        guard let scaled else { return "" }
        guard decimals > 0 else { return String(scaled) }
        let digits = String(scaled)
        let padded = String(repeating: "0", count: max(0, decimals + 1 - digits.count)) + digits
        return "\(padded.dropLast(decimals)).\(padded.suffix(decimals))"
    }

    /// The value in its own unit: `12.1` for 121 at one decimal.
    public var value: Double? {
        scaled.map { Double($0) / Double(Array(repeating: 10, count: decimals).reduce(1, *)) }
    }
}
