/// Whether remote estimation is on and, while it is, the provider and model meal photos are sent to
/// (platform 8.3): the model by its tag, and by the name Settings shows it by (estimation 13.8).
public enum RemoteEstimationStatus: Sendable, Equatable {
    case off
    case on(provider: String, modelTag: String, modelName: String)
}
