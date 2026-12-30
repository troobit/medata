import CoreLocation
import Testing
@testable import RemoteEstimation

/// Which place the phone is at (lookup 4.2). Reading the position and the map search are checked on the phone.
struct PlaceFinderTests {
    private let position = CLLocation(latitude: 53.3438, longitude: -6.2546)

    private func place(_ name: String, north: Double) -> (name: String, location: CLLocation) {
        (name, CLLocation(latitude: 53.3438 + north, longitude: -6.2546))
    }

    @Test func theNearestPlaceIsTheOne() {
        let places = [place("Far", north: 0.0004), place("Near", north: -0.0001), place("Between", north: 0.0002)]
        #expect(PlaceFinder.nearest(to: position, among: places) == "Near")
    }

    @Test func ofTwoAsNearTheFirstIsTheOne() {
        #expect(PlaceFinder.nearest(to: position, among: [place("One", north: 0.0001), place("Two", north: 0.0001)]) == "One")
    }

    @Test func withNoPlaceThereIsNone() {
        #expect(PlaceFinder.nearest(to: position, among: []) == nil)
    }
}
