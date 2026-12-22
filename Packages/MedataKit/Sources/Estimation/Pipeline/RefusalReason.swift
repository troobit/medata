/// Every case in which a capture is refused (7.1). The list is closed, because each case has its own
/// chip and hint on the capture-error page; any other shortfall gives an estimate with lower
/// confidence.
public enum RefusalReason: String, Sendable, Codable, CaseIterable {
    /// The oblique photo's tilt is more than 30° from 25°.
    case tooTilted
    /// Position tracking was lost between the two photos.
    case trackingLost
    /// The top-down photo shows no food.
    case noFood
    /// No resting surface can be found.
    case noSurface
    /// With usable depth, the resting-surface fit's residual exceeds 20 mm.
    case unevenSurface
    /// No method may be chosen, in 1-view.
    case noScale
    /// No method may be chosen, in 2-view.
    case noCard
    /// No food has a volume above zero.
    case noVolume

    /// A refusal at capture happens before the estimator runs; one at estimate is its own result.
    public enum Stage: String, Sendable, Codable {
        case capture, estimate
    }

    public var stage: Stage {
        switch self {
        case .tooTilted, .trackingLost: .capture
        default: .estimate
        }
    }

    /// Whether a remote request without volumes follows the refusal (12.8).
    public var allowsRemoteWithoutVolumes: Bool {
        switch self {
        case .tooTilted, .trackingLost, .noFood: false
        default: true
        }
    }

    /// The photo `Retry` returns to (7.3).
    public var retakes: PhotoRole {
        switch self {
        case .tooTilted, .trackingLost: .oblique
        default: .topDown
        }
    }
}
