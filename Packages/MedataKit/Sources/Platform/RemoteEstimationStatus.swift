/// Whether remote estimation is on, and where meal photos then go. Estimation supplies the value;
/// About reads it (platform 8.3).
public struct RemoteEstimationStatus: Equatable, Sendable {
    public var isOn: Bool
    /// The provider's name, as About shows it.
    public var provider: String
    /// The model's tag.
    public var model: String

    public init(isOn: Bool, provider: String, model: String) {
        self.isOn = isOn
        self.provider = provider
        self.model = model
    }

    public static let off = RemoteEstimationStatus(isOn: false, provider: "", model: "")
}
