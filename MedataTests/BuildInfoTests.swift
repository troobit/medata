import Foundation
import Platform
import Testing

@Test func stampHasShaOptionalDirtyAndTime() {
    #expect(BuildInfo.stamp.wholeMatch(of: /[0-9a-f]{7,}(-dirty)?-\d{8}-\d{6}/) != nil)
}
