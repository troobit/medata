import Foundation
import Launchers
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

    /// The app-icon quick actions (platform 7.1, voice 10.3).
    @Test func offersAQuickActionForEachLauncher() {
        let items = Bundle.main.object(forInfoDictionaryKey: "UIApplicationShortcutItems") as? [[String: Any]] ?? []
        #expect(items.map { $0["UIApplicationShortcutItemTitle"] as? String } == ["Capture", "Log dose", "Speak"])
        #expect(items.map { ($0["UIApplicationShortcutItemType"] as? String).flatMap(Launcher.init) } == [.capture, .logDose, .speak])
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
    ])
    func carriesAUsageLine(key: String) {
        let line = Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
        #expect(line.hasSuffix("."), "\(key): \(line)")
    }
}
