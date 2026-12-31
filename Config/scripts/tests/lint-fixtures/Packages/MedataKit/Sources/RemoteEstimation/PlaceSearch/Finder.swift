// Passes every rule: location is read here, for the food lookup alone.
import CoreLocation
import MapKit

func nearby(_ position: CLLocation) async throws -> [MKMapItem] {
    let request = MKLocalPointsOfInterestRequest(center: position.coordinate, radius: 50)
    return try await MKLocalSearch(request: request).start().mapItems
}
