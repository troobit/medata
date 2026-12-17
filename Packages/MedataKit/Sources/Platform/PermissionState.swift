/// What the module that owns a feature reports about the permission the feature needs (platform 3.4 to 3.7).
/// `undetermined` covers both not yet asked and a system that does not reveal whether access was denied,
/// as with reading from Apple Health.
public enum PermissionState: Sendable {
    case granted, denied, undetermined
}
