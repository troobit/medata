// Passes: PlaceSearch is the one folder that reads location.
import CoreLocation
import MapKit

func search(at position: CLLocation) -> MKLocalSearch {
    _ = CLServiceSession(authorization: .whenInUse)
    return MKLocalSearch(request: MKLocalPointsOfInterestRequest(center: position.coordinate, radius: 50))
}
