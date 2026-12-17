// Fails device_identity_or_location once on each line marked `expect`.
import AdSupport // expect
import CoreLocation // expect
import UIKit

func identifiers() -> [UUID?] {
    [
        UIDevice.current.identifierForVendor, // expect
        ASIdentifierManager.shared().advertisingIdentifier, // expect
    ]
}

let manager = CLLocationManager() // expect
