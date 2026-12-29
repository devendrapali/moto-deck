import Foundation
import CoreLocation
import Combine

/// One shared location manager for ride recording, navigation and SOS.
final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = LocationService()

    let manager = CLLocationManager()
    @Published private(set) var lastLocation: CLLocation?
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined

    private var handlers: [UUID: (CLLocation) -> Void] = [:]
    private var reasons = Set<String>()
    /// The last fix given to `handlers`.
    private var lastHandled: CLLocation?
    /// Every GPS fix (about one a second), for the dash map: called after
    /// `handlers`, on the main thread.
    var onFixes: (([CLLocation]) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone   // see didUpdateLocations
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        authorization = manager.authorizationStatus
    }

    var isAuthorized: Bool {
        authorization == .authorizedWhenInUse || authorization == .authorizedAlways
    }

    func requestPermission() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    /// Starts continuous updates (also while the phone is locked).
    func start(reason: String) {
        reasons.insert(reason)
        lastHandled = nil
        requestPermission()
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
    }

    func stop(reason: String) {
        reasons.remove(reason)
        guard reasons.isEmpty else { return }
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
    }

    func requestOneShot() {
        requestPermission()
        manager.requestLocation()
    }

    @discardableResult
    func addHandler(_ handler: @escaping (CLLocation) -> Void) -> UUID {
        let id = UUID()
        handlers[id] = handler
        return id
    }

    func removeHandler(_ id: UUID?) {
        guard let id else { return }
        handlers[id] = nil
    }

    // MARK: CLLocationManagerDelegate (delivered on the main thread)

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for location in locations {
            lastLocation = location
            // Recording and navigation get a fix every 5 m, as always. The
            // dash map needs them all, or it stutters in slow traffic.
            if let last = lastHandled, location.distance(from: last) < 5 { continue }
            lastHandled = location
            for handler in handlers.values { handler(location) }
        }
        onFixes?(locations)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Temporary failures are normal (tunnels etc.); keep going.
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
    }
}
