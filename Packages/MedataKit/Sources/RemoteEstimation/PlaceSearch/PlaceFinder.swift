import CoreLocation
import FoodLookup
import Foundation
import MapKit
import Platform
import Synchronization

/// Finds the shop, café or pub the phone is at, for a food lookup (lookup 4.2). This is the one place Medata reads
/// location. The position is a local value of `place()`: it is sent to Apple's map search and is in no property,
/// record, file or log line.
public final class PlaceFinder: PlaceFinding {
    /// How far a place can be, in metres.
    private static let radius = 50.0
    private static let kinds: [MKPointOfInterestCategory] = [.restaurant, .cafe, .bakery, .foodMarket, .store, .nightlife, .brewery]

    private let log: Log
    #if os(iOS)
    /// Held once permission has been asked for, as Core Location requires of what uses it.
    private let session = Mutex<CLServiceSession?>(nil)
    #endif

    public init(log: Log = Log(category: "lookup")) {
        self.log = log
    }

    public func place() async -> String? {
        guard let position = await Self.position() else { return failed("no_position") }
        let request = MKLocalPointsOfInterestRequest(center: position.coordinate, radius: Self.radius)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: Self.kinds)
        guard let found = try? await MKLocalSearch(request: request).start() else { return failed("map_search") }
        let places = found.mapItems.compactMap { item in item.name.map { (name: $0, location: item.location) } }
        return Self.nearest(to: position, among: places) ?? failed("nothing_near")
    }

    /// The first position there is, or nil where the user does not allow it.
    private static func position() async -> CLLocation? {
        do {
            for try await update in CLLocationUpdate.liveUpdates() {
                if let location = update.location { return location }
                if update.authorizationDenied || update.authorizationDeniedGlobally || update.authorizationRestricted { return nil }
            }
        } catch {}
        return nil
    }

    static func nearest(to position: CLLocation, among places: [(name: String, location: CLLocation)]) -> String? {
        places.min { $0.location.distance(from: position) < $1.location.distance(from: position) }?.name
    }

    private func failed(_ code: String) -> String? {
        log.error("place_search_failed", .named("code", .code(code)))
        return nil
    }

    // MARK: Permission (platform 3.4)

    /// Whether the user lets Medata read location while it is in use. Reading it asks for nothing.
    public var permission: PermissionState {
        switch CLLocationManager().authorizationStatus {
        case .notDetermined: .undetermined
        case .denied, .restricted: .denied
        default: .granted
        }
    }

    /// Asks for location while in use where the user has not been asked, and returns what then holds.
    public func requestPermission() async -> PermissionState {
        #if os(iOS)
        let asking = CLServiceSession(authorization: .whenInUse)
        session.withLock { $0 = asking }
        do {
            for try await diagnostic in asking.diagnostics {
                if diagnostic.authorizationDenied || diagnostic.authorizationDeniedGlobally || diagnostic.authorizationRestricted { return .denied }
                if permission != .undetermined { break }
            }
        } catch {}
        #endif
        return permission
    }
}
