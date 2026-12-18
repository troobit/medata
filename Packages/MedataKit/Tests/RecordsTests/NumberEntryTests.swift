import Testing
@testable import Records

/// Digits typed from the right against fixed decimal places (2.3–2.5).
struct NumberEntryTests {
    private func typed(_ digits: [Int], decimals: Int = 1, maximum: Int = 300, prefilled: Int? = nil) -> NumberEntry {
        var entry = NumberEntry(decimals: decimals, maximum: maximum, prefilled: prefilled)
        for digit in digits {
            entry.type(digit)
        }
        return entry
    }

    @Test func digitsEnterFromTheRight() {
        #expect(typed([1, 2, 1]).text == "12.1")
        #expect(typed([1, 2, 1]).scaled == 121)
        #expect(typed([5]).text == "0.5")
        #expect(typed([6, 2], decimals: 0, maximum: 999).text == "62")
        #expect(typed([1, 2], decimals: 2, maximum: 9999).text == "0.12")
    }

    @Test func deleteRemovesTheRightmostDigitUntilEmpty() {
        var entry = typed([1, 2, 1])
        entry.delete()
        #expect(entry.text == "1.2")
        entry.delete()
        #expect(entry.text == "0.1")
        entry.delete()
        #expect(entry.scaled == nil && entry.text == "")
        entry.delete()
        #expect(entry.scaled == nil)
    }

    @Test func zeroIsNotEmpty() {
        #expect(NumberEntry(decimals: 0, maximum: 999).scaled == nil)
        #expect(NumberEntry(decimals: 0, maximum: 999).text == "")
        #expect(typed([0], decimals: 0, maximum: 999).scaled == 0)
        #expect(typed([0], decimals: 0, maximum: 999).text == "0")
        #expect(typed([0]).text == "0.0")
    }

    @Test func aPrefilledValueIsReplacedByTheFirstDigit() {
        let entry = typed([], decimals: 0, maximum: 60, prefilled: 12)
        #expect(entry.scaled == 12 && entry.text == "12")
        #expect(typed([8], decimals: 0, maximum: 60, prefilled: 12).scaled == 8)
        #expect(typed([8, 1], decimals: 0, maximum: 60, prefilled: 12).scaled == 8)   // 81 is over 60
        #expect(typed([2, 4], decimals: 0, maximum: 60, prefilled: 12).scaled == 24)
    }

    @Test func aPrefilledValueIsEmptiedByTheFirstDelete() {
        var entry = NumberEntry(decimals: 0, maximum: 60, prefilled: 12)
        entry.delete()
        #expect(entry.scaled == nil)
        entry.type(4)
        entry.type(5)
        #expect(entry.scaled == 45)
    }

    @Test func aDigitPastTheMaximumIsDiscarded() {
        #expect(typed([3, 0, 1]).scaled == 30)
        #expect(typed([3, 0, 0]).scaled == 300)
        #expect(typed([3, 0, 0, 0]).scaled == 300)
        #expect(typed([6, 1], decimals: 0, maximum: 60).scaled == 6)
        #expect(typed([6, 0, 5], decimals: 0, maximum: 60).scaled == 60)
    }

    @Test func aDiscardedDigitLeavesAPrefilledValueInPlace() {
        // A first digit over the maximum is discarded, so the opening value is still replaceable.
        var entry = NumberEntry(decimals: 0, maximum: 5, prefilled: 3)
        entry.type(9)
        #expect(entry.scaled == 3)
        entry.type(4)
        #expect(entry.scaled == 4)
    }

    /// Seeded random keys: the value never exceeds the maximum and always equals a replay of the
    /// accepted keys, kept as the digit string they spell.
    @Test(arguments: 1 ... 20) func randomKeysAgreeWithAReplayOfTheAcceptedKeys(seed: Int) {
        var random = SplitMix64(seed: UInt64(seed))
        let decimals = Int.random(in: 0 ... 2, using: &random)
        // The fields' own maxima, so random keys reach the maximum exactly, and an arbitrary one.
        let maximum = [5, 60, 300, 999, Int.random(in: 1 ... 3000, using: &random)].randomElement(using: &random)!
        let prefilled = Bool.random(using: &random) ? Int.random(in: 0 ... maximum, using: &random) : nil
        var entry = NumberEntry(decimals: decimals, maximum: maximum, prefilled: prefilled)
        var digits = prefilled.map(String.init) ?? ""
        var replacing = prefilled != nil

        for step in 0 ..< 500 {
            let key = Int.random(in: 0 ... 10, using: &random)   // 10 is delete
            if key == 10 {
                entry.delete()
                digits = replacing ? "" : String(digits.dropLast())
                replacing = false
            } else {
                entry.type(key)
                let candidate = Self.canonical((replacing ? "" : digits) + String(key))
                if Int(candidate)! <= maximum {
                    digits = candidate
                    replacing = false
                }
            }
            #expect((entry.scaled ?? 0) <= maximum, "seed \(seed) step \(step)")
            #expect(entry.scaled == Int(digits), "seed \(seed) step \(step): \(String(describing: entry.scaled)) against \(digits)")
        }
    }

    /// The digits without leading zeros, keeping one zero for zero.
    private static func canonical(_ digits: String) -> String {
        let trimmed = digits.drop { $0 == "0" }
        return trimmed.isEmpty ? "0" : String(trimmed)
    }
}
