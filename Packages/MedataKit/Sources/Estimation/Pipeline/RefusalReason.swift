/// Why a capture is refused: the closed list of section 7's table. Each case has a chip and a
/// hint on the refusal overlay.
public enum RefusalReason: String, Sendable, Codable, CaseIterable {
    case tooTilted, trackingLost, noFood, noSurface, unevenSurface, noScale, noCard, noVolume

    /// A refusal at `capture` happens before the estimator runs; one at `estimate` is its own result.
    public enum Stage: String, Sendable, Codable {
        case capture, estimate
    }

    public var stage: Stage {
        switch self {
        case .tooTilted, .trackingLost: .capture
        case .noFood, .noSurface, .unevenSurface, .noScale, .noCard, .noVolume: .estimate
        }
    }

    /// Whether a remote request without volumes may follow the refusal (12.8).
    public var allowsRemoteWithoutVolumes: Bool {
        switch self {
        case .tooTilted, .trackingLost, .noFood: false
        case .noSurface, .unevenSurface, .noScale, .noCard, .noVolume: true
        }
    }

    /// The photo `Retry` returns to (7.3).
    public var retakes: PhotoRole {
        stage == .capture ? .oblique : .topDown
    }
}
