import CoreLocation
import FoodLookup
import Foundation
import MapKit
import Platform
import Synchronization

/// Finds the shop, café or pub the phone is at (lookup 4.2): the one place Medata reads location.
/// The position is a local of `place()`; it is kept nowhere, is in no log line and is sent only to
/// Apple's map search.
public final class PlaceFinder: PlaceFinding {
    private let log = Log(category: "lookup")
    #if os(iOS)
    private let session = Mutex<CLServiceSession?>(nil)
    #endif

    public init() {}

    /// Asks for the permission where it has not been asked, and waits for the user's answer.
    public func requestPermission() async -> PermissionState {
        #if os(iOS)
        session.withLock { held in
            if held == nil { held = CLServiceSession(authorization: .whenInUse) }
        }
        while CLLocationManager().authorizationStatus == .notDetermined {
            guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { break }
        }
        #endif
        return switch CLLocationManager().authorizationStatus {
        case .notDetermined: .undetermined
        case .denied, .restricted: .denied
        default: .granted
        }
    }

    public func place() async -> String? {
        do {
            guard let position = try await position() else {
                log.info("place_search_failed", .code("no_position"))
                return nil
            }
            let request = MKLocalPointsOfInterestRequest(center: position.coordinate, radius: 50)
            request.pointOfInterestFilter = MKPointOfInterestFilter(
                including: [.restaurant, .cafe, .bakery, .foodMarket, .store, .nightlife, .brewery]
            )
            let items = try await MKLocalSearch(request: request).start().mapItems
            let places = items.compactMap { item in item.name.map { (name: $0, coordinate: item.location.coordinate) } }
            let found = Self.nearest(to: position.coordinate, among: places)
            if found == nil { log.info("place_search_failed", .code("none_near")) }
            return found
        } catch {
            if !Task.isCancelled { log.info("place_search_failed", .code("error_\((error as NSError).code)")) }
            return nil
        }
    }

    /// The first position, or nil where none is given. An approximate position is not taken: it
    /// is out by kilometres, and the place nearest to it is somewhere else.
    private func position() async throws -> CLLocation? {
        for try await update in CLLocationUpdate.liveUpdates() {
            if update.authorizationDenied || update.authorizationDeniedGlobally || update.authorizationRestricted
                || update.accuracyLimited {
                return nil
            }
            if let location = update.location { return location }
        }
        return nil
    }

    /// The name of the place nearest to the position; the first of two as near.
    static func nearest(to position: CLLocationCoordinate2D, among places: [(name: String, coordinate: CLLocationCoordinate2D)]) -> String? {
        let from = CLLocation(latitude: position.latitude, longitude: position.longitude)
        func distance(_ coordinate: CLLocationCoordinate2D) -> CLLocationDistance {
            from.distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
        }
        return places.min { distance($0.coordinate) < distance($1.coordinate) }?.name
    }
}
