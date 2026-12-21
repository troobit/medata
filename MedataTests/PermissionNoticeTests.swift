@testable import Medata
import Platform
import Testing

/// What `PermissionNotice` shows for each permission state (platform 3.6, 3.7).
@MainActor
struct PermissionNoticeTests {
    @Test(arguments: [false, true])
    func deniedShowsTheFeaturesLineWithOpenSettings(receivedData: Bool) {
        let notice = PermissionNotice.notice(for: .denied, receivedData: receivedData, deniedLine: "Camera access denied")

        #expect(notice == PermissionNotice.Notice(line: "Camera access denied", opensSettings: true))
        #expect(PermissionNotice.openSettingsLabel == "Open Settings")
    }

    @Test func undeterminedWithNoDataSaysNoneWasReceivedAndClaimsNothing() throws {
        let notice = try #require(
            PermissionNotice.notice(for: .undetermined, receivedData: false, deniedLine: "Bluetooth access denied")
        )

        #expect(notice.line == "No data received")
        #expect(!notice.opensSettings)
        for claim in ["access", "denied", "granted", "allowed", "permission"] {
            #expect(!notice.line.lowercased().contains(claim), "no claim about access: \(claim)")
        }
    }

    /// Apple Health words what it has not received (glucose 4.4); the line still claims nothing.
    @Test func aFeatureCanWordWhatItHasNotReceived() {
        let notice = PermissionNotice.notice(for: .undetermined, receivedData: false, deniedLine: "", noDataLine: "No readings received")

        #expect(notice == PermissionNotice.Notice(line: "No readings received", opensSettings: false))
    }

    @Test(arguments: [(PermissionState.granted, false), (.granted, true), (.undetermined, true)])
    func showsNothingOtherwise(state: PermissionState, receivedData: Bool) {
        #expect(PermissionNotice.notice(for: state, receivedData: receivedData, deniedLine: "Camera access denied") == nil)
    }
}
