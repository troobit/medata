import Foundation

/// Which code this build is (platform 5.1).
public enum BuildInfo {
    /// `<git short sha>[-dirty]-<YYYYMMDD-HHMMSS>`, written into the Info.plist by `Config/scripts/stamp.sh`.
    /// A process with no stamped Info.plist, such as `swift test`, reads `unstamped`.
    public static let stamp = Bundle.main.object(forInfoDictionaryKey: "MedataBuildStamp") as? String ?? "unstamped"

    #if DEBUG
    public static let configuration = "Debug"
    #else
    public static let configuration = "Release"
    #endif
}
