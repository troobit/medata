import Platform
import Testing

struct BuildInfoTests {
    @Test func stampHasTheStampFormat() {
        #expect(BuildInfo.stamp.wholeMatch(of: /[0-9a-f]{7,}(-dirty)?-\d{8}-\d{6}/) != nil, "stamp: \(BuildInfo.stamp)")
    }

    @Test func configurationIsDebugInADebugBuild() {
        #expect(BuildInfo.configuration == "Debug")
    }
}
