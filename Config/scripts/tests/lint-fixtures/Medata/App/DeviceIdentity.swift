// Fails device_identity once on each line marked `expect`.
import AdSupport // expect
import UIKit

func identifiers() -> [UUID?] {
    [
        UIDevice.current.identifierForVendor, // expect
        ASIdentifierManager.shared().advertisingIdentifier, // expect
    ]
}
