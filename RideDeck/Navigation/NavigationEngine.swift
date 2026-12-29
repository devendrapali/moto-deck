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
    /// The next stop still ahead (the destination on a one-stop route),
    /// for the dash's Ride stats screen.
    var nextStopName: String = ""

    var eta: Date { Date().addingTimeInterval(remainingSeconds) }
}

extension NavigationEngine {
    /// Name of the first stop whose leg hasn't ended yet. A stop sent as
    /// "lat, lng" without a friendly name shows as "Stop N".
    static func nextStopName(_ route: PlannedRoute, progress: Double) -> String {
        var index = max(0, route.stops.count - 1)
        for (i, end) in route.legEndDistances.enumerated() where end > progress + 35 {
            index = i
            break
        }
        if index < route.names.count, !route.names[index].isEmpty { return route.names[index] }
        guard index < route.stops.count else { return route.destinationName }
        let stop = route.stops[index]
        let looksLikeCoordinates = stop.allSatisfy { "0123456789.,- ".contains($0) }
        return looksLikeCoordinates ? "Stop \(index + 1)" : stop
    }
}

/// Follows the rider along a Google route: snaps GPS fixes to the route,
/// works out the next turn, speaks it and reroutes when the rider leaves it.
final class NavigationEngine: ObservableObject {
    @Published private(set) var route: PlannedRoute?
    @Published private(set) var snapshot: NavSnapshot?
    @Published private(set) var isRouting = false
    @Published var lastError: String?

    /// Demo mode only (screenshots): shows a route and a next turn without GPS.
    func demoShow(route: PlannedRoute, snapshot: NavSnapshot) {
        guard Demo.isActive else { return }
        self.route = route
        self.snapshot = snapshot
    }

    let voice = VoiceGuide()
    var onRouteChanged: ((PlannedRoute?) -> Void)?

    private var segmentHint = 0
    private var progressMeters: Double = 0
    private var offRouteCount = 0
    private var lastReroute = Date.distantPast
    /// Reroutes that failed in a row (no signal): spaces out retries and keeps quiet.
    private var rerouteFailures = 0
    /// Look along the whole route on the next fix (start, or after leaving it),
    /// so a saved trip route works from wherever the rider joins it.
    private var needsFullSearch = true
    private var spokenFar = Set<Int>()
    private var spokenNear = Set<Int>()
    private var handlerID: UUID?
    private let location = LocationService.shared

    var isActive: Bool { route != nil }

    /// Which way the route goes here and just ahead; empty when off the route.
    var routeHeadings: [Double] {
        guard let route, offRouteCount == 0, route.points.count > 1 else { return [] }
        let total = route.cumulative.last ?? 0
        let marks: [Double] = [progressMeters - 20, progressMeters, progressMeters + 30].map { min(max($0, 0), total) }
        return zip(marks, marks.dropFirst()).filter { $1 - $0 > 3 }.map { a, b in
            PlannedRoute.heading(from: route.coordinate(atDistance: a), to: route.coordinate(atDistance: b))
        }
    }

    // MARK: Start / stop

    /// Starts guidance. `names` are friendly stop names; `preplanned` is a
    /// route already fetched for the preview (reused if it's fresh and starts
    /// near the rider, to avoid a second Google request). `offline` is a
    /// route saved with a trip, used when Google can't be reached.
    @MainActor
    func start(stops: [String], names: [String]? = nil, preplanned: PlannedRoute? = nil,
               offline: PlannedRoute? = nil) async throws {
        location.start(reason: "nav")
        isRouting = true
        defer { isRouting = false }
        let origin = try await currentCoordinate()
        var planned: PlannedRoute
        var usedOffline = false
        if let preplanned, preplanned.stops == stops, Date().timeIntervalSince(preplanned.createdAt) < 600,
           let from = preplanned.origin, Geo.distance(from, origin) < 300 {
            planned = preplanned
        } else {
            do {
                planned = try await RoutesAPI.computeRoute(from: origin, stops: stops)
            } catch {
                guard let offline, Self.isConnectionProblem(error) else { throw error }
                planned = offline
                usedOffline = true
            }
        }
        if let names, names.count == stops.count { planned.names = names }
        rerouteFailures = usedOffline ? 1 : 0       // no signal: don't announce reroutes
        apply(planned)
        if handlerID == nil {
            handlerID = location.addHandler { [weak self] loc in self?.update(with: loc) }
        }
        if let first = planned.steps.first(where: { !$0.instruction.isEmpty }) {
            voice.speak("Starting route to \(planned.destinationName). \(first.instruction)")
        }
        if usedOffline { lastError = "No signal – using the route saved for offline." }
        if let loc = location.lastLocation { update(with: loc) }
    }

    /// True for "no internet / timed out" – not for a key or route problem.
    static func isConnectionProblem(_ error: Error) -> Bool {
        if error is URLError { return true }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain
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
        needsFullSearch = true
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
        let tolerance = max(45, loc.horizontalAccuracy * 1.5)
        var best = Self.nearest(route, here: here, from: lo, to: hi)
        var jumped = false
        if best.dist > tolerance && (needsFullSearch || offRouteCount >= 2) {
            // Joined the route somewhere else (a saved trip started mid-way,
            // or back on the route after a detour without signal).
            let whole = Self.nearest(route, here: here, from: 0, to: pts.count - 2)
            if whole.dist < best.dist { best = whole }
            jumped = best.dist <= tolerance
        }
        needsFullSearch = false
        let offRoute = best.dist > tolerance
        if jumped {
            offRouteCount = 0
            segmentHint = best.seg
            progressMeters = best.along
        } else if offRoute {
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
                               arrived: arrived, destinationName: route.destinationName,
                               nextStopName: Self.nextStopName(route, progress: progressMeters))

        announce(nextIndex: nextIndex, instruction: instruction, distance: distanceToTurn, speed: speed, arrived: arrived)

        // Retries are spaced out while there's no signal: 25 s, 50 s, 100 s … 5 min.
        let wait: Double = min(25 * pow(2, Double(min(rerouteFailures, 4))), 300)
        if offRouteCount >= 3 && Date().timeIntervalSince(lastReroute) > wait && !isRouting {
            reroute(from: here)
        }
    }

    /// Closest point of route segments `from...to` to `here`.
    private static func nearest(_ route: PlannedRoute, here: CLLocationCoordinate2D,
                                from lo: Int, to hi: Int) -> (dist: Double, seg: Int, along: Double) {
        let pts: [CLLocationCoordinate2D] = route.points
        var best: (dist: Double, seg: Int, along: Double) = (Double.greatestFiniteMagnitude, lo, 0)
        guard lo <= hi, hi + 1 < pts.count else { return best }
        for i in lo...hi {
            let a: Geo.XY = Geo.project(pts[i], origin: here)
            let b: Geo.XY = Geo.project(pts[i + 1], origin: here)
            let dx: Double = b.x - a.x
            let dy: Double = b.y - a.y
            let len2: Double = dx * dx + dy * dy
            var t: Double = 0
            if len2 > 0 { t = max(0, min(1, -(a.x * dx + a.y * dy) / len2)) }
            let px: Double = a.x + t * dx
            let py: Double = a.y + t * dy
            let d: Double = (px * px + py * py).squareRoot()
            if d < best.dist {
                let segLen: Double = route.cumulative[i + 1] - route.cumulative[i]
                best = (d, i, route.cumulative[i] + t * segLen)
            }
        }
        return best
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
        if rerouteFailures == 0 { voice.speak("Rerouting.") }
        Task { @MainActor in
            self.isRouting = true
            defer { self.isRouting = false }
            do {
                var planned = try await RoutesAPI.computeRoute(from: here, stops: remainingStops)
                if remainingNames.count == remainingStops.count { planned.names = remainingNames }
                if self.rerouteFailures > 0 { self.voice.speak("New route.") }
                self.rerouteFailures = 0
                self.apply(planned)
            } catch {
                self.rerouteFailures += 1
                // Keep the current route: rejoining it picks up guidance again.
                self.lastError = Self.isConnectionProblem(error)
                    ? "No signal – can't reroute. Rejoin the route to continue guidance."
                    : error.localizedDescription
            }
        }
    }
}
