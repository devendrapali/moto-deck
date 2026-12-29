import Foundation
import SwiftData
import ActivityKit
import CoreLocation
import Combine

/// Ties ride recording, navigation, the dash and the Live Activity together.
final class AppModel: ObservableObject {
    let recorder = RideRecorder()
    let nav = NavigationEngine()
    let dash = DashController()
    private let live = LiveActivityManager()

    @Published var selectedTab = 0
    @Published var activeStops: [String] = []      // friendly names (titles, Live Activity)
    @Published var activeQueries: [String] = []    // what Google gets (address or "lat, lng")
    @Published var startError: String?
    @Published var isStarting = false
    /// A place shared from Google Maps, waiting for the route planner to pick it up.
    @Published var pendingPlace: SharedPlace?
    @Published var shareError: String?
    @Published var resolvingShare = false

    private var timer: Timer?

    init() {
        recorder.routeHeadings = { [weak self] in self?.nav.routeHeadings ?? [] }
        nav.onRouteChanged = { [weak self] route in
            self?.dash.setRoute(route)
            if let points = route?.points, points.count > 1 {
                // Download the dash map along the route while we still have signal.
                Task.detached(priority: .utility) {
                    let themes = DashMapTheme.prefetchThemes(at: points.first)
                    let result = await MapTileStore.shared.prefetch(route: points, themes: themes)
                    if result.needed > 0 {
                        DashLog.shared.add("Map tiles: \(result.needed) along route, \(result.downloaded) downloaded, \(result.failed) failed")
                    }
                    if let error = MapTileStore.shared.lastError { DashLog.shared.add(error) }
                }
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    var isRiding: Bool { recorder.isRecording }

    // MARK: Places shared from Google Maps

    /// `motodeck://share?text=<shared text or link>` from the share extension.
    /// GPS height for the dash, only when the phone trusts it (±50 m).
    static func dashAltitude(_ location: CLLocation) -> Double? {
        let accuracy: Double = location.verticalAccuracy
        guard accuracy > 0, accuracy <= 50 else { return nil }
        return location.altitude
    }

    func handleIncoming(_ url: URL) {
        guard url.scheme?.lowercased() == "motodeck" else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let text = items.first { $0.name == "text" || $0.name == "url" }?.value ?? ""
        guard !text.isEmpty else { return }
        Task { @MainActor in await openShared(text: text) }
    }

    /// Resolves a Google Maps link and hands it to the route planner (Ride tab).
    @MainActor
    func openShared(text: String) async {
        shareError = nil
        resolvingShare = true
        defer { resolvingShare = false }
        selectedTab = 1
        do {
            pendingPlace = try await GoogleMapsShare.resolve(text: text)
        } catch {
            shareError = error.localizedDescription
        }
    }

    // MARK: Ride lifecycle

    @MainActor
    func startRide(stops: [String], names: [String]? = nil, preplanned: PlannedRoute? = nil,
                   offline: PlannedRoute? = nil, navigate: Bool, connectDash: Bool) async {
        startError = nil
        isStarting = true
        defer { isStarting = false }
        let pairs = Self.clean(stops, names)
        let cleanStops = pairs.map(\.0)
        let cleanNames = pairs.map(\.1)
        activeStops = cleanNames
        activeQueries = cleanStops

        if !recorder.isRecording {
            recorder.start()
            live.start(name: cleanNames.last.map { "To \($0)" } ?? "Ride", startDate: recorder.startDate ?? Date())
        }
        if navigate && !cleanStops.isEmpty {
            do {
                try await nav.start(stops: cleanStops, names: cleanNames, preplanned: preplanned, offline: offline)
                dash.screen = .routeSketch
            } catch {
                startError = error.localizedDescription
            }
        }
        if connectDash && AppSettings.hasDash && !dash.isActive {
            dash.connect(routeTitle: cleanNames.last ?? "Moto Deck")
        }
    }

    @MainActor
    func navigate(to stops: [String], names: [String]? = nil, preplanned: PlannedRoute? = nil) async {
        startError = nil
        let pairs = Self.clean(stops, names)
        guard !pairs.isEmpty else { return }
        activeStops = pairs.map(\.1)
        activeQueries = pairs.map(\.0)
        do {
            try await nav.start(stops: activeQueries, names: activeStops, preplanned: preplanned)
            dash.screen = .routeSketch
        } catch {
            startError = error.localizedDescription
        }
    }

    func stopNavigation() {
        nav.stop()
        activeStops = []
        activeQueries = []
    }

    /// Drops empty stops and pairs each query with its friendly name.
    private static func clean(_ stops: [String], _ names: [String]?) -> [(String, String)] {
        stops.enumerated().compactMap { i, raw in
            let query = raw.trimmingCharacters(in: .whitespaces)
            guard !query.isEmpty else { return nil }
            let name = names.flatMap { i < $0.count ? $0[i].trimmingCharacters(in: .whitespaces) : nil } ?? ""
            return (query, name.isEmpty ? query : name)
        }
    }

    /// Ends the ride and saves it (or throws it away with `save: false`).
    /// Returns the saved ride.
    @discardableResult
    func stopRide(context: ModelContext, bike: Bike?, maintenance: [MaintenanceItem], save: Bool = true) -> Ride? {
        let destination = activeStops.last ?? ""
        nav.stop()
        dash.disconnect()
        live.end()
        activeStops = []
        activeQueries = []
        guard let draft = recorder.finish(destination: destination) else { return nil }
        guard save else { return nil }                        // rider chose "End without saving"
        guard draft.distanceMeters > 50 else { return nil }   // ignore accidental starts

        let ride = Ride(title: Self.title(for: draft), startDate: draft.startDate, endDate: draft.endDate,
                        distanceMeters: draft.distanceMeters, movingSeconds: draft.movingSeconds,
                        maxSpeedKmh: draft.maxSpeedKmh, elevationGainMeters: draft.elevationGain,
                        destination: draft.destination, track: draft.points)
        context.insert(ride)
        if let bike, AppSettings.autoOdometer {
            bike.odometerKm += draft.distanceMeters / 1000
            NotificationService.checkKmReminders(items: maintenance, odometer: bike.odometerKm)
        }
        try? context.save()
        return ride
    }

    private static func title(for draft: RideDraft) -> String {
        if !draft.destination.isEmpty { return "Ride to \(draft.destination)" }
        let hour = Calendar.current.component(.hour, from: draft.startDate)
        switch hour {
        case 5..<12: return "Morning ride"
        case 12..<17: return "Afternoon ride"
        case 17..<21: return "Evening ride"
        default: return "Night ride"
        }
    }

    // MARK: 1 Hz updates for dash + lock screen

    private func tick() {
        guard recorder.isRecording || nav.isActive || dash.isActive else { return }
        let seconds = recorder.startDate.map { Date().timeIntervalSince($0) } ?? 0
        let snapshot = nav.snapshot
        let location = LocationService.shared.lastLocation
        dash.update(speedKmh: recorder.isRecording ? recorder.currentSpeedKmh : max(0, (location?.speed ?? 0) * 3.6),
                    tripKm: recorder.distanceMeters / 1000, rideSeconds: seconds,
                    averageKmh: recorder.averageSpeedKmh, nav: snapshot,
                    location: location?.coordinate,
                    course: recorder.lastCourse >= 0 ? recorder.lastCourse : (location.flatMap(Geo.reliableCourse) ?? -1),
                    altitude: location.flatMap(Self.dashAltitude),
                    climbMeters: recorder.elevationGain, topSpeedKmh: recorder.maxSpeedKmh)

        if recorder.isRecording {
            live.update(RideActivityAttributes.ContentState(
                speedKmh: recorder.currentSpeedKmh,
                distanceKm: recorder.distanceMeters / 1000,
                nextTurnText: snapshot.map { $0.arrived ? "Arrived" : $0.instruction },
                nextTurnDistanceText: snapshot.map { Fmt.distance($0.distanceToTurn) },
                maneuverSymbol: snapshot?.maneuver.sfSymbol,
                dashConnected: dash.isConnected))
        }
    }
}

final class LiveActivityManager {
    private var activity: Activity<RideActivityAttributes>?
    private var lastUpdate = Date.distantPast
    private var lastState: RideActivityAttributes.ContentState?

    func start(name: String, startDate: Date) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = RideActivityAttributes(rideName: name, startDate: startDate)
        let state = RideActivityAttributes.ContentState(speedKmh: 0, distanceKm: 0, nextTurnText: nil,
                                                        nextTurnDistanceText: nil, maneuverSymbol: nil,
                                                        dashConnected: false)
        activity = try? Activity.request(attributes: attributes,
                                         content: ActivityContent(state: state, staleDate: nil),
                                         pushType: nil)
    }

    func update(_ state: RideActivityAttributes.ContentState) {
        guard let activity else { return }
        let turnChanged = state.nextTurnText != lastState?.nextTurnText
        guard turnChanged || Date().timeIntervalSince(lastUpdate) >= 3 else { return }
        lastUpdate = Date()
        lastState = state
        Task { await activity.update(ActivityContent(state: state, staleDate: nil)) }
    }

    func end() {
        guard let activity else { return }
        self.activity = nil
        lastState = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}
