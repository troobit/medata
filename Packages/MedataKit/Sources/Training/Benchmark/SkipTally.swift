/// How many inputs a command skipped, for each reason it can skip one (training 1.4). `Reason` is
/// the command's own closed list, whose raw values are printed.
public struct SkipTally<Reason: CaseIterable & Hashable & Sendable & RawRepresentable<String>>: Sendable, CustomStringConvertible {
    private var held: [Reason: Int] = [:]

    public init() {}

    public mutating func add(_ reason: Reason) {
        held[reason, default: 0] += 1
    }

    public subscript(_ reason: Reason) -> Int {
        held[reason, default: 0]
    }

    /// Every reason in the order it is declared, those with no skip included.
    public var counts: [(reason: Reason, count: Int)] {
        Reason.allCases.map { ($0, self[$0]) }
    }

    /// One line for each reason.
    public var description: String {
        counts.map { "\($0.reason.rawValue): \($0.count)" }.joined(separator: "\n")
    }
}
