/// Whether remote estimation is on and, while it is, the provider and model meal photos are sent to
/// (platform 8.3). The estimation spec supplies it; until then it is off.
public enum RemoteEstimationStatus: Sendable, Equatable {
    case off
    case on(provider: String, modelTag: String)
}
