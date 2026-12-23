/// Whether remote estimation is on and, while it is, the provider and model meal photos are sent to
/// (platform 8.3): the selected entry's provider name, display name and tag (estimation 13.8).
public enum RemoteEstimationStatus: Sendable, Equatable {
    case off
    case on(provider: String, model: String, modelTag: String)
}
