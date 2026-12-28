import Foundation
import CoreLocation

/// A Google route saved with a trip, so turn-by-turn works without signal
/// (mountain roads). Stored as JSON in `Trip.offlineRoute`.
struct SavedRoute: Codable {
    struct Step: Codable {
        var instruction: String
        var maneuver: Maneuver
        var startDistance: Double
        var length: Double
        var googleManeuver: String
    }

    var lats: [Double]
    var lngs: [Double]
    var cumulative: [Double]
    var steps: [Step]
    var legEndDistances: [Double]
    var distanceMeters: Double
    var durationSeconds: Double
    var stops: [String]
    var names: [String]
    var travelMode: String
    var createdAt: Date
    var originLat: Double?
    var originLng: Double?

    init(_ route: PlannedRoute) {
        lats = route.points.map(\.latitude)
        lngs = route.points.map(\.longitude)
        cumulative = route.cumulative
        steps = route.steps.map {
            Step(instruction: $0.instruction, maneuver: $0.maneuver, startDistance: $0.startDistance,
                 length: $0.length, googleManeuver: $0.googleManeuver)
        }
        legEndDistances = route.legEndDistances
        distanceMeters = route.distanceMeters
        durationSeconds = route.durationSeconds
        stops = route.stops
        names = route.names
        travelMode = route.travelMode
        createdAt = route.createdAt
        originLat = route.origin?.latitude
        originLng = route.origin?.longitude
    }

    var points: [CLLocationCoordinate2D] {
        zip(lats, lngs).map { CLLocationCoordinate2D(latitude: $0.0, longitude: $0.1) }
    }

    var planned: PlannedRoute {
        var origin: CLLocationCoordinate2D?
        if let originLat, let originLng { origin = CLLocationCoordinate2D(latitude: originLat, longitude: originLng) }
        let routeSteps: [RouteStep] = steps.map {
            RouteStep(instruction: $0.instruction, maneuver: $0.maneuver, startDistance: $0.startDistance,
                      length: $0.length, googleManeuver: $0.googleManeuver)
        }
        return PlannedRoute(points: points, cumulative: cumulative, steps: routeSteps,
                            legEndDistances: legEndDistances, distanceMeters: distanceMeters,
                            durationSeconds: durationSeconds, stops: stops, travelMode: travelMode,
                            names: names, createdAt: createdAt, origin: origin)
    }

    var data: Data? { try? JSONEncoder().encode(self) }

    static func from(_ data: Data?) -> SavedRoute? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(SavedRoute.self, from: data)
    }
}

/// Saving a trip for riding without signal: the route (one Google Routes
/// request) and, for the dash, the map tiles along it in both looks.
enum OfflineTrip {
    /// Tiles are kept this long (same as the normal map cache), then deleted.
    static var keepDays: Int { AppSettings.mapKeepDays }
    /// Tiles per look: enough for about 2,000 km (≈ 5–6 tiles per km per look).
    static let tileLimit = 12_000

    /// The looks to save: both, so the dash map works day and night.
    static var themes: [MapTheme] {
        AppSettings.hasDash && AppSettings.dashMapTiles ? [.dark, .light] : []
    }

    /// Tiles a route needs (before checking what's already saved).
    static func tileCount(_ route: SavedRoute) -> Int {
        let looks = themes
        guard !looks.isEmpty else { return 0 }
        return MapTileStore.routeKeys(route.points, themes: looks, limit: tileLimit).count
    }

    /// A fresh GPS position (waits up to 10 s).
    @MainActor
    static func currentLocation() async throws -> CLLocationCoordinate2D {
        let location = LocationService.shared
        if let loc = location.lastLocation, Date().timeIntervalSince(loc.timestamp) < 120 { return loc.coordinate }
        location.requestOneShot()
        for _ in 0..<40 {
            try await Task.sleep(nanoseconds: 250_000_000)
            if let loc = location.lastLocation, Date().timeIntervalSince(loc.timestamp) < 120 { return loc.coordinate }
        }
        throw NSError(domain: "RideDeck", code: 2,
                      userInfo: [NSLocalizedDescriptionKey: "Waiting for GPS – try again in a moment."])
    }

    /// Asks Google for the route from `origin` through the trip's stops.
    static func planRoute(from origin: CLLocationCoordinate2D, stops: [String]) async throws -> SavedRoute {
        let planned = try await RoutesAPI.computeRoute(from: origin, stops: stops)
        return SavedRoute(planned)
    }

    /// Downloads the map along the route. `progress` gets (done, to do).
    static func downloadMap(_ route: SavedRoute,
                            progress: @escaping @Sendable (Int, Int) -> Void) async -> (needed: Int, downloaded: Int, failed: Int) {
        let looks = themes
        guard !looks.isEmpty else { return (0, 0, 0) }
        return await MapTileStore.shared.prefetch(route: route.points, themes: looks, limit: tileLimit, progress: progress)
    }

    /// Share of the route's map saved on the phone (0…1) and when the first
    /// of those tiles expires; nil if no map is needed.
    static func mapReady(_ route: SavedRoute) -> (fraction: Double, expires: Date?)? {
        let looks = themes
        guard !looks.isEmpty else { return nil }
        let count = MapTileStore.shared.savedCount(route: route.points, themes: looks, limit: tileLimit)
        guard count.total > 0 else { return nil }
        let expires: Date? = count.oldest?.addingTimeInterval(Double(keepDays) * 86_400)
        return (Double(count.saved) / Double(count.total), expires)
    }
}
