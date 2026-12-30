// Fails location_outside_place_search once on each line marked `expect`.
import CoreLocation // expect
import MapKit // expect

func watch() {
    let session = CLServiceSession(authorization: .whenInUse) // expect
    let updates = CLLocationUpdate.liveUpdates() // expect
}

let request = MKLocalPointsOfInterestRequest(center: center, radius: 50) // expect
let search = MKLocalSearch(request: request) // expect
