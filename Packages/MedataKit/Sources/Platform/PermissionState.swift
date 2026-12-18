/// Whether a feature has the system access it needs (platform 3.4–3.7). The module that owns the
/// feature asks for access when the feature is first used and reports this; the app's
/// `PermissionNotice` shows it.
public enum PermissionState: Sendable, Equatable {
    case granted
    case denied
    /// Not yet asked, or the system does not reveal the answer, as for reading from Apple Health.
    case undetermined
}
