// Fails location_outside_place_search once on each line marked `expect`, though the module may make requests.
import CoreLocation // expect
import MapKit // expect

let manager = CLLocationManager() // expect

func search(at centre: CLLocationCoordinate2D) { // expect
    _ = CLServiceSession(authorization: .whenInUse) // expect
    let request = MKLocalPointsOfInterestRequest(center: centre, radius: 50) // expect
    _ = MKLocalSearch(request: request) // expect
}
