import Foundation
@testable import Medata
import Testing

/// What the shutter tap reads of `Model host` (estimation 15.2): an address only while developer
/// mode and the switch are both on.
@MainActor
final class ModelHostTests {
    private let suite = "ModelHostTests-\(UUID())"
    private let defaults: UserDefaults

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    @Test func offByDefault() {
        #expect(CaptureModel.hostAddress(defaults, developerModeOn: true) == nil)
    }

    @Test func noEffectWhileDeveloperModeIsOff() {
        defaults.set(true, forKey: CaptureModel.modelHostKey)
        defaults.set("192.168.1.20:8791", forKey: CaptureModel.modelHostAddressKey)
        #expect(CaptureModel.hostAddress(defaults, developerModeOn: false) == nil)
        #expect(CaptureModel.hostAddress(defaults, developerModeOn: true) == "192.168.1.20:8791")
    }

    @Test func theAddressIsReadOnlyWithTheSwitchOnAndOneSet() {
        defaults.set(" 192.168.1.20:8791 ", forKey: CaptureModel.modelHostAddressKey)
        #expect(CaptureModel.hostAddress(defaults, developerModeOn: true) == nil, "switch off")
        defaults.set(true, forKey: CaptureModel.modelHostKey)
        #expect(CaptureModel.hostAddress(defaults, developerModeOn: true) == "192.168.1.20:8791")
        defaults.set("  ", forKey: CaptureModel.modelHostAddressKey)
        #expect(CaptureModel.hostAddress(defaults, developerModeOn: true) == nil, "no address")
    }
}
