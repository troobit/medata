import Testing
@testable import Records

/// Digits entered from the right against fixed decimal places (records 2.3–2.5).
struct NumberEntryTests {
    @Test func digitsEnterFromTheRight() {
        var glucose = NumberEntry(decimals: 1, maximum: 300)
        glucose.type(1)
        #expect(glucose.text == "0.1")
        glucose.type(2)
        #expect(glucose.text == "1.2")
        glucose.type(1)
        #expect(glucose.text == "12.1")
        #expect(glucose.scaled == 121)

        var carbs = NumberEntry(decimals: 0, maximum: 999)
        carbs.type(6)
        carbs.type(2)
        #expect(carbs.text == "62")
        #expect(carbs.scaled == 62)
    }

    @Test func deleteRemovesTheRightmostDigitAndTheLastLeavesTheFieldEmpty() {
        var entry = NumberEntry(decimals: 1, maximum: 300)
        for digit in [1, 2, 1] { entry.type(digit) }
        entry.delete()
        #expect(entry.text == "1.2")
        entry.delete()
        #expect(entry.text == "0.1")
        entry.delete()
        #expect(entry.scaled == nil)
        #expect(entry.text == "")
        // Delete on an empty field changes nothing.
        entry.delete()
        #expect(entry.scaled == nil)
    }

    @Test func aTypedZeroIsNotEmpty() {
        var entry = NumberEntry(decimals: 0, maximum: 999)
        #expect(entry.scaled == nil)
        #expect(entry.text == "")
        entry.type(0)
        #expect(entry.scaled == 0)
        #expect(entry.text == "0")
        entry.delete()
        #expect(entry.scaled == nil)

        var tenths = NumberEntry(decimals: 1, maximum: 300)
        tenths.type(0)
        #expect(tenths.text == "0.0")
    }

    @Test func aPrefilledValueIsReplacedByTheFirstDigit() {
        var entry = NumberEntry(decimals: 0, maximum: 60, prefilled: 12)
        #expect(entry.scaled == 12)
        #expect(entry.text == "12")
        entry.type(4)
        #expect(entry.scaled == 4)
        // From then on it is an ordinary field.
        entry.type(1)
        #expect(entry.scaled == 41)
        entry.delete()
        #expect(entry.scaled == 4)
    }

    @Test func aPrefilledValueIsEmptiedByTheFirstDelete() {
        var entry = NumberEntry(decimals: 0, maximum: 60, prefilled: 12)
        entry.delete()
        #expect(entry.scaled == nil)
        entry.type(7)
        #expect(entry.scaled == 7)
    }

    @Test func aDigitPastTheMaximumIsDiscarded() {
        var insulin = NumberEntry(decimals: 0, maximum: 60)
        insulin.type(6)
        insulin.type(1)
        #expect(insulin.scaled == 6)
        insulin.type(0)
        #expect(insulin.scaled == 60)
        insulin.type(0)
        #expect(insulin.scaled == 60)

        var glucose = NumberEntry(decimals: 1, maximum: 300)
        for digit in [3, 0, 0, 1] { glucose.type(digit) }
        #expect(glucose.text == "30.0")
    }

    @Test func anythingButADigitIsDiscarded() {
        var entry = NumberEntry(decimals: 0, maximum: 999, prefilled: 12)
        entry.type(10)
        entry.type(-1)
        #expect(entry.scaled == 12)
        // The prefilled value is still untouched, so a digit replaces it.
        entry.type(3)
        #expect(entry.scaled == 3)
    }

    /// Types seeded random keys into random fields. The value never exceeds the maximum, and
    /// always equals what the accepted keys alone give a field with no maximum, so a discarded
    /// key leaves nothing behind.
    @Test(arguments: [0x5EED, 0xBEEF, 0x1234_5678, 0xDEC0DE, 0xFACADE])
    func theValueNeverExceedsTheMaximumAndEqualsAReplayOfTheAcceptedKeys(seed: UInt64) {
        var generator = SplitMix64(state: seed)
        for round in 0..<400 {
            let decimals = Int.random(in: 0...2, using: &generator)
            let maximum = Int.random(in: 1...3000, using: &generator)
            let prefilled = Bool.random(using: &generator) ? Int.random(in: 0...maximum, using: &generator) : nil
            var entry = NumberEntry(decimals: decimals, maximum: maximum, prefilled: prefilled)
            var replay = NumberEntry(decimals: decimals, maximum: .max, prefilled: prefilled)

            for step in 0..<40 {
                // Nil is the delete key; one key in four.
                let key = Int.random(in: 0...3, using: &generator) == 0 ? nil : Int.random(in: 0...9, using: &generator)
                let before = entry
                if let key { entry.type(key) } else { entry.delete() }
                // A key that changed nothing was discarded (or was a delete of an empty field).
                if entry != before {
                    if let key { replay.type(key) } else { replay.delete() }
                }

                let place = "seed \(seed) round \(round) step \(step)"
                #expect((entry.scaled ?? 0) <= maximum, "\(place): \(entry.text) is above \(maximum)")
                #expect(entry.scaled == replay.scaled, "\(place)")
                #expect(entry.text == replay.text, "\(place)")
            }
        }
    }
}

/// A small seeded generator, so a failure replays from its seed.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
