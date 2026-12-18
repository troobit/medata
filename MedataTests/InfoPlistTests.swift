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
