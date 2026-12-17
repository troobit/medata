import UIKit

@MainActor
func vendorIdentifier() -> UUID? {
    UIDevice.current.identifierForVendor
}
