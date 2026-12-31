import Foundation
import CoreLocation

// MARK: - Maneuvers

enum Maneuver: String, Codable {
    case straight, left, right, slightLeft, slightRight, sharpLeft, sharpRight
    case uturnLeft, uturnRight, rampLeft, rampRight, forkLeft, forkRight, merge
    case roundaboutLeft, roundaboutRight, depart, arrive, ferry

    init(google: String?) {
        switch google ?? "" {
        case "TURN_LEFT": self = .left
        case "TURN_RIGHT": self = .right
        case "TURN_SLIGHT_LEFT": self = .slightLeft
        case "TURN_SLIGHT_RIGHT": self = .slightRight
        case "TURN_SHARP_LEFT": self = .sharpLeft
        case "TURN_SHARP_RIGHT": self = .sharpRight
        case "UTURN_LEFT": self = .uturnLeft
        case "UTURN_RIGHT": self = .uturnRight
        case "RAMP_LEFT": self = .rampLeft
        case "RAMP_RIGHT": self = .rampRight
        case "FORK_LEFT": self = .forkLeft
        case "FORK_RIGHT": self = .forkRight
        case "MERGE": self = .merge
        case "ROUNDABOUT_LEFT": self = .roundaboutLeft
        case "ROUNDABOUT_RIGHT": self = .roundaboutRight
        case "DEPART": self = .depart
        case "FERRY", "FERRY_TRAIN": self = .ferry
        default: self = .straight
        }
    }

    /// Turn angle in degrees, 0 = straight ahead, positive = right.
    var angle: Double {
        switch self {
        case .straight, .depart, .merge, .ferry, .arrive: return 0
        case .slightLeft, .rampLeft, .forkLeft: return -45
        case .slightRight, .rampRight, .forkRight: return 45
        case .left: return -90
        case .right: return 90
        case .sharpLeft: return -135
        case .sharpRight: return 135
        case .uturnLeft: return -180
        case .uturnRight: return 180
        case .roundaboutLeft: return -90
        case .roundaboutRight: return 90
        }
    }

    var sfSymbol: String {
        switch self {
        case .straight, .depart, .merge, .ferry: return "arrow.up"
        case .left: return "arrow.turn.up.left"
        case .right: return "arrow.turn.up.right"
        case .slightLeft, .rampLeft, .forkLeft: return "arrow.up.left"
        case .slightRight, .rampRight, .forkRight: return "arrow.up.right"
        case .sharpLeft: return "arrow.down.left"
        case .sharpRight: return "arrow.down.right"
        case .uturnLeft: return "arrow.uturn.down"
        case .uturnRight: return "arrow.uturn.down"
        case .roundaboutLeft: return "arrow.triangle.turn.up.right.circle"
        case .roundaboutRight: return "arrow.triangle.turn.up.right.circle"
        case .arrive: return "flag.checkered"
        }
    }

    var isRoundabout: Bool { self == .roundaboutLeft || self == .roundaboutRight }
    var isUTurn: Bool { self == .uturnLeft || self == .uturnRight }
}

// MARK: - Route model

struct RouteStep {
    var instruction: String
    var maneuver: Maneuver
    var startDistance: Double      // metres along the whole route
    var length: Double
    var googleManeuver = ""        // Google's own code, e.g. ROUNDABOUT_LEFT (for the dash log)
}

struct PlannedRoute {
    var points: [CLLocationCoordinate2D]
    var cumulative: [Double]       // metres along route for each point
    var steps: [RouteStep]
    var legEndDistances: [Double]  // where each leg (stop) ends
    var distanceMeters: Double
    var durationSeconds: Double
    var stops: [String]            // what was sent to Google (address or "lat, lng")
    var travelMode: String
    var names: [String] = []       // friendly names for the stops, if known
    var createdAt = Date()
    var origin: CLLocationCoordinate2D?

    var destinationName: String { names.last ?? stops.last ?? "Destination" }
}

enum RoutesAPIError: LocalizedError {
    case missingKey
    case noStops
    case http(Int, String)
    case noRoute

    var errorDescription: String? {
        switch self {
        case .missingKey: return "Add your Google Maps API key in Settings first."
        case .noStops: return "Enter a destination."
        case .http(let code, let message): return "Google Routes error \(code): \(message)"
        case .noRoute: return "Google couldn't find a route to that place."
        }
    }
}

// MARK: - Google Routes API client

enum RoutesAPI {
    private struct LatLng: Codable { var latitude: Double?; var longitude: Double? }
    private struct Poly: Codable { var encodedPolyline: String? }
    private struct NavInstruction: Codable { var maneuver: String?; var instructions: String? }
    private struct Step: Codable {
        var distanceMeters: Double?
        var polyline: Poly?
        var navigationInstruction: NavInstruction?
    }
    private struct Leg: Codable { var steps: [Step]?; var distanceMeters: Double? }
    private struct Route: Codable {
        var distanceMeters: Double?
        var duration: String?
        var polyline: Poly?
        var legs: [Leg]?
    }
    private struct Response: Codable { var routes: [Route]? }
    private struct ErrorBody: Codable {
        struct Inner: Codable { var message: String? }
        var error: Inner?
    }

    static func computeRoute(from origin: CLLocationCoordinate2D, stops: [String]) async throws -> PlannedRoute {
        let mode = AppSettings.travelMode
        do {
            return try await request(origin: origin, stops: stops, travelMode: mode)
        } catch RoutesAPIError.http(let code, let msg) where code == 400 && mode == "TWO_WHEELER" {
            // Two-wheeler routing isn't available everywhere – fall back to driving.
            _ = msg
            return try await request(origin: origin, stops: stops, travelMode: "DRIVE")
        } catch RoutesAPIError.noRoute where mode == "TWO_WHEELER" {
            // In some countries Google answers "OK" with no two-wheeler route.
            return try await request(origin: origin, stops: stops, travelMode: "DRIVE")
        }
    }

    private static func waypoint(_ text: String) -> [String: Any] {
        let parts = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 2, let lat = Double(parts[0]), let lon = Double(parts[1]),
           abs(lat) <= 90, abs(lon) <= 180 {
            return ["location": ["latLng": ["latitude": lat, "longitude": lon]]]
        }
        return ["address": text]
    }

    private static func request(origin: CLLocationCoordinate2D, stops rawStops: [String],
                                travelMode: String) async throws -> PlannedRoute {
        let key = AppSettings.googleApiKey
        guard !key.isEmpty else { throw RoutesAPIError.missingKey }
        let stops = rawStops.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard let destination = stops.last else { throw RoutesAPIError.noStops }

        var body: [String: Any] = [
            "origin": ["location": ["latLng": ["latitude": origin.latitude, "longitude": origin.longitude]]],
            "destination": waypoint(destination),
            "travelMode": travelMode,
            "polylineQuality": "HIGH_QUALITY",
            "languageCode": "en",
            "units": "METRIC",
        ]
        if stops.count > 1 {
            body["intermediates"] = stops.dropLast().map { waypoint($0) }
        }

        var req = URLRequest(url: URL(string: "https://routes.googleapis.com/directions/v2:computeRoutes")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "X-Goog-Api-Key")
        req.setValue("routes.distanceMeters,routes.duration,routes.polyline.encodedPolyline,routes.legs.distanceMeters,routes.legs.steps.distanceMeters,routes.legs.steps.polyline.encodedPolyline,routes.legs.steps.navigationInstruction",
                     forHTTPHeaderField: "X-Goog-FieldMask")
        if let bundleID = Bundle.main.bundleIdentifier {
            // Lets you restrict the key to this iOS app in Google Cloud.
            req.setValue(bundleID, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let message = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error?.message
                ?? String(data: data, encoding: .utf8) ?? ""
            throw RoutesAPIError.http(status, message)
        }
        ApiUsage.record(.routes)        // billed even when Google finds no route
        guard let route = try JSONDecoder().decode(Response.self, from: data).routes?.first else {
            throw RoutesAPIError.noRoute
        }
        var planned = build(route: route, stops: stops, travelMode: travelMode)
        planned.origin = origin
        return planned
    }

    private static func build(route: Route, stops: [String], travelMode: String) -> PlannedRoute {
        var points: [CLLocationCoordinate2D] = []
        var steps: [RouteStep] = []
        var legEnds: [Double] = []
        var cumulative: [Double] = []

        func append(_ coords: [CLLocationCoordinate2D]) {
            for c in coords {
                if let last = points.last {
                    if abs(last.latitude - c.latitude) < 1e-7 && abs(last.longitude - c.longitude) < 1e-7 { continue }
                    cumulative.append(cumulative.last! + Geo.distance(last, c))
                } else {
                    cumulative.append(0)
                }
                points.append(c)
            }
        }

        for leg in route.legs ?? [] {
            for step in leg.steps ?? [] {
                let start = cumulative.last ?? 0
                append(Polyline.decode(step.polyline?.encodedPolyline ?? ""))
                let end = cumulative.last ?? start
                steps.append(RouteStep(instruction: step.navigationInstruction?.instructions ?? "",
                                       maneuver: Maneuver(google: step.navigationInstruction?.maneuver),
                                       startDistance: start,
                                       length: max(end - start, step.distanceMeters ?? 0),
                                       googleManeuver: step.navigationInstruction?.maneuver ?? ""))
            }
            legEnds.append(cumulative.last ?? 0)
        }
        if points.count < 2 {
            points = []
            cumulative = []
            append(Polyline.decode(route.polyline?.encodedPolyline ?? ""))
        }
        let total = cumulative.last ?? (route.distanceMeters ?? 0)
        let seconds = Double((route.duration ?? "0s").replacingOccurrences(of: "s", with: "")) ?? 0
        return PlannedRoute(points: points, cumulative: cumulative, steps: steps,
                            legEndDistances: legEnds.isEmpty ? [total] : legEnds,
                            distanceMeters: route.distanceMeters ?? total,
                            durationSeconds: seconds, stops: stops, travelMode: travelMode)
    }
}

// MARK: - Geometry helpers

enum Polyline {
    /// Decodes Google's encoded polyline format.
    static func decode(_ encoded: String) -> [CLLocationCoordinate2D] {
        let bytes = Array(encoded.utf8)
        var coords: [CLLocationCoordinate2D] = []
        var index = 0
        var lat = 0
        var lon = 0

        func nextValue() -> Int? {
            var result = 0
            var shift = 0
            while index < bytes.count {
                let b = Int(bytes[index]) - 63
                index += 1
                result |= (b & 0x1F) << shift
                shift += 5
                if b < 0x20 {
                    return (result & 1) != 0 ? ~(result >> 1) : (result >> 1)
                }
            }
            return nil
        }

        while index < bytes.count {
            guard let dLat = nextValue(), let dLon = nextValue() else { break }
            lat += dLat
            lon += dLon
            coords.append(CLLocationCoordinate2D(latitude: Double(lat) / 1e5, longitude: Double(lon) / 1e5))
        }
        return coords
    }
}

enum Geo {
    /// GPS course only when it can be trusted: moving at least 8 km/h with
    /// a decent fix. Standing still, iPhone GPS reports a few km/h of noise
    /// with a random course, which spun the dash map at traffic lights.
    static func reliableCourse(_ loc: CLLocation) -> Double? {
        guard loc.course >= 0, loc.speed >= 2.2,
              loc.horizontalAccuracy >= 0, loc.horizontalAccuracy <= 30 else { return nil }
        if loc.courseAccuracy < 0 || loc.courseAccuracy > 40 { return nil }
        return loc.course
    }

    static func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    /// Compass direction from `a` to `b` in degrees: 0 = north, 90 = east.
    static func bearing(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        let p = project(b, origin: a)
        let degrees: Double = atan2(p.x, p.y) * 180 / .pi
        return degrees < 0 ? degrees + 360 : degrees
    }

    struct XY {
        var x: Double
        var y: Double
    }

    /// Local flat projection in metres around `origin` (fine for a few km).
    static func project(_ c: CLLocationCoordinate2D, origin: CLLocationCoordinate2D) -> XY {
        let mPerDegLat = 111_320.0
        let mPerDegLon = 111_320.0 * cos(origin.latitude * .pi / 180)
        return XY(x: (c.longitude - origin.longitude) * mPerDegLon,
                  y: (c.latitude - origin.latitude) * mPerDegLat)
    }
}

extension PlannedRoute {
    /// The point `meters` along the route line.
    func coordinate(atDistance meters: Double) -> CLLocationCoordinate2D {
        guard let first = points.first, points.count == cumulative.count, points.count > 1 else {
            return points.first ?? CLLocationCoordinate2D()
        }
        if meters <= 0 { return first }
        var lo = 0
        var hi = cumulative.count - 1
        if meters >= cumulative[hi] { return points[hi] }
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if cumulative[mid] <= meters { lo = mid } else { hi = mid }
        }
        let span = cumulative[hi] - cumulative[lo]
        let t = span > 0 ? (meters - cumulative[lo]) / span : 0
        let a = points[lo], b = points[hi]
        return CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * t,
                                      longitude: a.longitude + (b.longitude - a.longitude) * t)
    }

    /// How much the route turns at `meters`: degrees, positive = right,
    /// from the heading 40 m before to the heading 40 m after.
    func bend(atDistance meters: Double, span: Double = 40) -> Double {
        let before = coordinate(atDistance: max(0, meters - span))
        let here = coordinate(atDistance: meters)
        let after = coordinate(atDistance: meters + span)
        let inHeading = Self.heading(from: before, to: here)
        let outHeading = Self.heading(from: here, to: after)
        var diff = outHeading - inHeading
        while diff > 180 { diff -= 360 }
        while diff < -180 { diff += 360 }
        return diff
    }

    static func heading(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        let p = Geo.project(b, origin: a)
        return atan2(p.x, p.y) * 180 / .pi
    }
}
