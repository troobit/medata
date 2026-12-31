import Foundation
import Testing

struct InfoPlistTests {
    @Test func allowsPortraitAndBothLandscapeOrientations() {
        let orientations = Bundle.main.object(forInfoDictionaryKey: "UISupportedInterfaceOrientations") as? [String]
        #expect(Set(orientations ?? []) == [
            "UIInterfaceOrientationPortrait",
            "UIInterfaceOrientationLandscapeLeft",
            "UIInterfaceOrientationLandscapeRight",
        ])
    }

    /// Plain HTTP goes to the model host on the local network and nowhere else (estimation 15.3, 15.4).
    @Test func allowsPlainHTTPOnTheLocalNetworkOnly() {
        let security = Bundle.main.object(forInfoDictionaryKey: "NSAppTransportSecurity") as? [String: Any]
        #expect(security?.count == 1)
        #expect(security?["NSAllowsLocalNetworking"] as? Bool == true)
    }

    /// The app-icon quick actions: each type is a `Launcher`'s raw value, which `SceneDelegate` opens (platform 7.1, voice 10.3).
    @Test func hasAQuickActionForEachLauncher() {
        let items = Bundle.main.object(forInfoDictionaryKey: "UIApplicationShortcutItems") as? [[String: String]] ?? []
        #expect(items.compactMap { $0["UIApplicationShortcutItemType"] } == ["capture", "logDose", "speak"])
        #expect(items.compactMap { $0["UIApplicationShortcutItemTitle"] } == ["Capture", "Log dose", "Speak"])
    }

    /// One line per permission a feature requests (platform 3.4). Info.plist preprocessing would
    /// cut a value at `//`, so each line is checked for its full text being present.
    @Test(arguments: [
        "NSCameraUsageDescription",
        "NSHealthShareUsageDescription",
        "NSBluetoothAlwaysUsageDescription",
        "NSSpeechRecognitionUsageDescription",
        "NSMicrophoneUsageDescription",
        "NSLocalNetworkUsageDescription",
        "NSLocationWhenInUseUsageDescription",
    ])
    func carriesAUsageLine(key: String) {
        let line = Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
        #expect(line.hasSuffix("."), "\(key): \(line)")
    }

    /// What the position is for (lookup 4.2).
    @Test func saysWhatTheLocationIsFor() {
        let line = Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") as? String
        #expect(line == "Finds the shop, café or pub you are at when you look up a food.")
    }
}
