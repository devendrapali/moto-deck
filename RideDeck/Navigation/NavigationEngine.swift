import Foundation
import CoreLocation
import Combine

struct NavSnapshot: Equatable {
    var maneuver: Maneuver
    var instruction: String
    var distanceToTurn: Double
    var remainingMeters: Double
    var remainingSeconds: Double
    var offRoute: Bool
    var arrived: Bool
    var destinationName: String

    var eta: Date { Date().addingTimeInterval(remainingSeconds) }
}

/// Follows the rider along a Google route: snaps GPS fixes to the route,
/// works out the next turn, speaks it and reroutes when the rider leaves it.
final class NavigationEngine: ObservableObject {
    @Published private(set) var route: PlannedRoute?
    @Published private(set) var snapshot: NavSnapshot?
    @Published private(set) var isRouting = false
    @Published var lastError: String?

    let voice = VoiceGuide()
    var onRouteChanged: ((PlannedRoute?) -> Void)?

    private var segmentHint = 0
    private var progressMeters: Double = 0
    private var offRouteCount = 0
    private var lastReroute = Date.distantPast
    private var spokenFar = Set<Int>()
    private var spokenNear = Set<Int>()
    private var handlerID: UUID?
    private let location = LocationService.shared

    var isActive: Bool { route != nil }

    // MARK: Start / stop

    /// Starts guidance. `names` are friendly stop names; `preplanned` is a
    /// route already fetched for the preview (reused if it's fresh and starts
    /// near the rider, to avoid a second Google request).
    @MainActor
    func start(stops: [String], names: [String]? = nil, preplanned: PlannedRoute? = nil) async throws {
        location.start(reason: "nav")
        isRouting = true
        defer { isRouting = false }
        let origin = try await currentCoordinate()
        var planned: PlannedRoute
        if let preplanned, preplanned.stops == stops, Date().timeIntervalSince(preplanned.createdAt) < 600,
           let from = preplanned.origin, Geo.distance(from, origin) < 300 {
            planned = preplanned
        } else {
            planned = try await RoutesAPI.computeRoute(from: origin, stops: stops)
        }
        if let names, names.count == stops.count { planned.names = names }
        apply(planned)
        if handlerID == nil {
            handlerID = location.addHandler { [weak self] loc in self?.update(with: loc) }
        }
        if let first = planned.steps.first(where: { !$0.instruction.isEmpty }) {
            voice.speak("Starting route to \(planned.destinationName). \(first.instruction)")
        }
        if let loc = location.lastLocation { update(with: loc) }
    }

    func stop() {
        location.removeHandler(handlerID)
        handlerID = nil
        location.stop(reason: "nav")
        route = nil
        snapshot = nil
        onRouteChanged?(nil)
    }

    private func apply(_ planned: PlannedRoute) {
        route = planned
        segmentHint = 0
        progressMeters = 0
        offRouteCount = 0
        spokenFar.removeAll()
        spokenNear.removeAll()
        lastError = nil
        onRouteChanged?(planned)
    }

    @MainActor
    private func currentCoordinate() async throws -> CLLocationCoordinate2D {
        if let loc = location.lastLocation, Date().timeIntervalSince(loc.timestamp) < 120 {
            return loc.coordinate
        }
        location.requestOneShot()
        for _ in 0..<40 {
            try await Task.sleep(nanoseconds: 250_000_000)
            if let loc = location.lastLocation, Date().timeIntervalSince(loc.timestamp) < 120 {
                return loc.coordinate
            }
        }
        throw NSError(domain: "RideDeck", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "Waiting for GPS – try again in a moment."])
    }

    // MARK: Progress tracking

    private func update(with loc: CLLocation) {
        guard let route, route.points.count >= 2, loc.horizontalAccuracy >= 0 else { return }
        let here = loc.coordinate
        let pts = route.points

        // Search near the last known segment first.
        let lo = max(0, segmentHint - 10)
        let hi = min(pts.count - 2, segmentHint + 300)
        guard lo <= hi else { return }
        var best = (dist: Double.greatestFiniteMagnitude, seg: segmentHint, along: progressMeters)
        for i in lo...hi {
            let a = Geo.project(pts[i], origin: here)
            let b = Geo.project(pts[i + 1], origin: here)
            let dx = b.x - a.x, dy = b.y - a.y
            let len2 = dx * dx + dy * dy
            var t = 0.0
            if len2 > 0 { t = max(0, min(1, -(a.x * dx + a.y * dy) / len2)) }
            let px = a.x + t * dx, py = a.y + t * dy
            let d = (px * px + py * py).squareRoot()
            if d < best.dist {
                let segLen = route.cumulative[i + 1] - route.cumulative[i]
                best = (d, i, route.cumulative[i] + t * segLen)
            }
        }

        let tolerance = max(45, loc.horizontalAccuracy * 1.5)
        let offRoute = best.dist > tolerance
        if offRoute {
            offRouteCount += 1
        } else {
            offRouteCount = 0
            segmentHint = best.seg
            // Small backward jumps are GPS noise; keep the furthest sensible position.
            if best.along >= progressMeters - 30 { progressMeters = best.along }
        }

        let total = route.cumulative.last ?? route.distanceMeters
        let remaining = max(0, total - progressMeters)

        // The step we're on is the last one that started behind us; the
        // maneuver to show is the start of the following step.
        var currentIndex = 0
        for (i, step) in route.steps.enumerated() where step.startDistance <= progressMeters + 1 {
            currentIndex = i
        }
        let nextIndex = currentIndex + 1
        let maneuver: Maneuver
        let instruction: String
        let distanceToTurn: Double
        if nextIndex < route.steps.count {
            let next = route.steps[nextIndex]
            maneuver = next.maneuver
            instruction = next.instruction
            distanceToTurn = max(0, next.startDistance - progressMeters)
        } else {
            maneuver = .arrive
            instruction = "Arrive at \(route.destinationName)"
            distanceToTurn = remaining
        }

        let speed = max(loc.speed, 0)
        let plannedPace = route.distanceMeters > 0 ? route.durationSeconds / route.distanceMeters : 0.12
        let remainingSeconds = speed > 3 ? min(remaining / speed, remaining * plannedPace * 1.5) : remaining * plannedPace
        let arrived = remaining < 35

        snapshot = NavSnapshot(maneuver: maneuver, instruction: instruction,
                               distanceToTurn: distanceToTurn, remainingMeters: remaining,
                               remainingSeconds: remainingSeconds, offRoute: offRoute && offRouteCount >= 2,
                               arrived: arrived, destinationName: route.destinationName)

        announce(nextIndex: nextIndex, instruction: instruction, distance: distanceToTurn, speed: speed, arrived: arrived)

        if offRouteCount >= 3 && Date().timeIntervalSince(lastReroute) > 25 && !isRouting {
            reroute(from: here)
        }
    }

    private func announce(nextIndex: Int, instruction: String, distance: Double, speed: Double, arrived: Bool) {
        guard AppSettings.voiceGuidance, !instruction.isEmpty else { return }
        if arrived {
            if !spokenNear.contains(-1) {
                spokenNear.insert(-1)
                voice.speak("You have arrived.")
            }
            return
        }
        let farThreshold = max(400, speed * 25)
        if distance > 150 && distance <= farThreshold && !spokenFar.contains(nextIndex) {
            spokenFar.insert(nextIndex)
            voice.speak("In \(Fmt.distance(distance).replacingOccurrences(of: " m", with: " metres").replacingOccurrences(of: " km", with: " kilometres")), \(instruction)")
        } else if distance <= max(60, speed * 6) && !spokenNear.contains(nextIndex) {
            spokenNear.insert(nextIndex)
            spokenFar.insert(nextIndex)
            voice.speak(instruction)
        }
    }

    private func reroute(from here: CLLocationCoordinate2D) {
        guard let route else { return }
        lastReroute = Date()
        // Drop stops we've already passed.
        var remainingStops = route.stops
        var remainingNames = route.names
        let passedLegs = route.legEndDistances.dropLast().filter { $0 < progressMeters + 60 }.count
        if passedLegs > 0 && passedLegs < remainingStops.count {
            remainingStops = Array(remainingStops.dropFirst(passedLegs))
            if remainingNames.count > passedLegs { remainingNames = Array(remainingNames.dropFirst(passedLegs)) }
        }
        voice.speak("Rerouting.")
        Task { @MainActor in
            self.isRouting = true
            defer { self.isRouting = false }
            do {
                var planned = try await RoutesAPI.computeRoute(from: here, stops: remainingStops)
                if remainingNames.count == remainingStops.count { planned.names = remainingNames }
                self.apply(planned)
            } catch {
                self.lastError = error.localizedDescription
            }
        }
    }
}
