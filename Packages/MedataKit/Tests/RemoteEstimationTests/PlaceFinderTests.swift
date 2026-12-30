import CoreLocation
import Testing
@testable import RemoteEstimation

/// Which of the places the map search returns is taken (lookup 4.2). Reading the position and the
/// search itself are checked on the phone.
struct PlaceFinderTests {
    private let position = CLLocationCoordinate2D(latitude: 53.3438, longitude: -6.2546)

    private func place(_ name: String, north: Double) -> (name: String, coordinate: CLLocationCoordinate2D) {
        (name, CLLocationCoordinate2D(latitude: position.latitude + north, longitude: position.longitude))
    }

    @Test func theNearestNameIsTaken() {
        let places = [place("Far", north: 0.0004), place("Near", north: -0.0001), place("Middle", north: 0.0002)]
        #expect(PlaceFinder.nearest(to: position, among: places) == "Near")
    }

    @Test func noPlaceIsNoName() {
        #expect(PlaceFinder.nearest(to: position, among: []) == nil)
    }

    @Test func theFirstOfTwoAtTheSameDistanceIsTaken() {
        let places = [place("First", north: 0.0001), place("Second", north: 0.0001)]
        #expect(PlaceFinder.nearest(to: position, among: places) == "First")
    }
}
