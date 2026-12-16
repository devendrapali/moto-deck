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

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = 5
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
            for handler in handlers.values { handler(location) }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Temporary failures are normal (tunnels etc.); keep going.
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
    }
}
