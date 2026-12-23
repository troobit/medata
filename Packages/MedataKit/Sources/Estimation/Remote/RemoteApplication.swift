/// A remote answer as applied to a meal: one correction for the whole answer (12.4), in one way
/// (12.12), carrying the model's tag as it stood when the answer was made (12.11).
public struct RemoteApplication: Sendable, Codable, Equatable {
    public var way: RemoteWay
    /// Lowercase, as `sonnet5.5`.
    public var tag: String
    public var answer: RemoteAnswer

    public init(way: RemoteWay, tag: String, answer: RemoteAnswer) {
        self.way = way
        self.tag = tag
        self.answer = answer
    }
}

/// What the estimate order says to do with a valid answer (12.4): apply it before the review in a
/// way, or hold it for `Use <model tag>`, which applies it in a way.
public enum RemoteDecision: Sendable, Equatable {
    case apply(RemoteWay)
    case hold(use: RemoteWay)
}

extension RemoteApplication {
    /// Among `model`'s entries in the path's order placed above the chosen method's, the way of the
    /// highest: the answer is applied in it before the review. With none above, the answer is held,
    /// and `Use <model tag>` applies it in the way of the model's highest entry anywhere in the
    /// order, or `whole` where the order holds neither (12.4, Q38). No precedence is written here:
    /// the order says which comes first.
    public static func decide(order: PathOrder, chosen: MethodName, model: String) -> RemoteDecision {
        let chosenPlace = order.entries.firstIndex { $0.key == chosen.rawValue } ?? order.entries.endIndex
        var ways: [(place: Int, way: RemoteWay)] = []
        for (place, entry) in order.entries.enumerated() {
            if case .remote(model, let way) = entry { ways.append((place, way)) }
        }
        if let above = ways.first, above.place < chosenPlace { return .apply(above.way) }
        return .hold(use: ways.first?.way ?? .whole)
    }
}
