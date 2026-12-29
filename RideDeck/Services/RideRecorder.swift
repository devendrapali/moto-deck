import Foundation
import CoreLocation
import Combine

struct RideDraft {
    var startDate: Date
    var endDate: Date
    var distanceMeters: Double
    var movingSeconds: Double
    var maxSpeedKmh: Double
    var elevationGain: Double
    var points: [TrackPoint]
    var destination: String
}

/// Records a ride from GPS fixes. Runs in the background thanks to the
/// "location" background mode.
final class RideRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var startDate: Date?
    @Published private(set) var distanceMeters: Double = 0
    @Published private(set) var currentSpeedKmh: Double = 0
    @Published private(set) var maxSpeedKmh: Double = 0
    @Published private(set) var movingSeconds: Double = 0
    @Published private(set) var elevationGain: Double = 0
    @Published private(set) var lastCourse: Double = -1

    private(set) var points: [TrackPoint] = []
    private var lastAccepted: CLLocation?
    private var altitudeAnchor: Double?
    private var handlerID: UUID?
    private var headingFilter = HeadingFilter()
    /// Where the route goes here and just ahead (from navigation).
    var routeHeadings: () -> [Double] = { [] }
    private let location = LocationService.shared

    var averageSpeedKmh: Double {
        movingSeconds > 0 ? distanceMeters / movingSeconds * 3.6 : 0
    }

    /// Demo mode only (screenshots): shows a ride in progress without GPS.
    func demoShow(start: Date, distanceMeters: Double, speedKmh: Double, maxSpeedKmh: Double, movingSeconds: Double) {
        guard Demo.isActive else { return }
        isRecording = true
        startDate = start
        self.distanceMeters = distanceMeters
        currentSpeedKmh = speedKmh
        self.maxSpeedKmh = maxSpeedKmh
        self.movingSeconds = movingSeconds
    }

    func start() {
        guard !isRecording else { return }
        reset()
        isRecording = true
        startDate = Date()
        handlerID = location.addHandler { [weak self] loc in self?.handle(loc) }
        location.start(reason: "ride")
    }

    func finish(destination: String) -> RideDraft? {
        guard isRecording, let startDate else { return nil }
        location.removeHandler(handlerID)
        handlerID = nil
        location.stop(reason: "ride")
        isRecording = false
        let draft = RideDraft(startDate: startDate, endDate: Date(), distanceMeters: distanceMeters,
                              movingSeconds: movingSeconds, maxSpeedKmh: maxSpeedKmh,
                              elevationGain: elevationGain, points: points, destination: destination)
        reset()
        return draft
    }

    private func reset() {
        startDate = nil
        distanceMeters = 0
        currentSpeedKmh = 0
        maxSpeedKmh = 0
        movingSeconds = 0
        elevationGain = 0
        lastCourse = -1
        headingFilter.reset()
        points = []
        lastAccepted = nil
        altitudeAnchor = nil
    }

    private func handle(_ loc: CLLocation) {
        guard isRecording, loc.horizontalAccuracy >= 0, loc.horizontalAccuracy <= 35 else { return }
        let speedKmh = max(0, loc.speed) * 3.6
        currentSpeedKmh = speedKmh
        if let course = Geo.reliableCourse(loc) {
            headingFilter.add(course: course, speedKmh: speedKmh, time: loc.timestamp.timeIntervalSince1970,
                              routeHeadings: routeHeadings())
            lastCourse = headingFilter.heading
        }

        if let last = lastAccepted {
            let d = loc.distance(from: last)
            let dt = loc.timestamp.timeIntervalSince(last.timestamp)
            guard dt > 0 else { return }
            if d < 4 && speedKmh < 3 { return }          // standing still / GPS jitter
            if d / dt > 70 { return }                    // impossible jump (>250 km/h)
            distanceMeters += d
            if speedKmh >= 3 || d / dt >= 0.8 { movingSeconds += min(dt, 30) }
        }

        if loc.verticalAccuracy >= 0 && loc.verticalAccuracy < 15 {
            if let anchor = altitudeAnchor {
                let dz = loc.altitude - anchor
                if abs(dz) >= 4 {
                    if dz > 0 { elevationGain += dz }
                    altitudeAnchor = loc.altitude
                }
            } else {
                altitudeAnchor = loc.altitude
            }
        }

        maxSpeedKmh = max(maxSpeedKmh, speedKmh)
        lastAccepted = loc
        points.append(TrackPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
                                 alt: loc.altitude, speed: max(0, loc.speed),
                                 t: loc.timestamp.timeIntervalSince1970))
    }
}
