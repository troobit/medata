import Foundation

/// Which code this build is (specs/platform/requirements.md 5.1, 5.2).
public enum BuildInfo {
    /// `<git short sha>[-dirty]-<YYYYMMDD-HHMMSS>`, from the Info.plist key `MedataBuildStamp`
    /// that the stamp build phase fills. Empty where the key is absent, as in package tests.
    public static let stamp = Bundle.main.object(forInfoDictionaryKey: "MedataBuildStamp") as? String ?? ""

    #if DEBUG
    public static let configuration = "Debug"
    #else
    public static let configuration = "Release"
    #endif
}
