import SwiftUI
import UIKit
import CoreLocation
import GoogleMaps

/// Hands the Google key to the Maps SDK. The SDK accepts a key once per
/// launch, so a key added later takes effect here immediately, but a
/// changed key needs an app restart.
enum MapsSDK {
    private(set) static var configured = false

    @discardableResult
    static func configureIfPossible() -> Bool {
        if configured { return true }
        if Demo.isActive { configured = true; return true }   // still pictures stand in for the map
        let key = AppSettings.googleApiKey
        guard !key.isEmpty else { return false }
        configured = GMSServices.provideAPIKey(key)
        return configured
    }
}

enum PlannerMapStyle: String, CaseIterable, Identifiable {
    case standard, dark, satellite, terrain, hybrid
    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "Standard"
        case .dark: return "Dark"
        case .satellite: return "Satellite"
        case .terrain: return "Terrain"
        case .hybrid: return "Hybrid"
        }
    }
}

/// A stop on the planned route.
struct MapStop: Identifiable, Equatable {
    var id = UUID()
    var name: String
    var query: String                       // sent to Google: address or "lat, lng"
    var coordinate: CLLocationCoordinate2D?

    static func == (a: MapStop, b: MapStop) -> Bool {
        a.id == b.id && a.name == b.name && a.query == b.query
            && a.coordinate?.latitude == b.coordinate?.latitude
            && a.coordinate?.longitude == b.coordinate?.longitude
    }
}

/// One-shot camera move; a new id triggers it.
struct MapCameraRequest: Equatable {
    enum Target {
        case fitAll
        case focus(CLLocationCoordinate2D)
    }
    var id = UUID()
    var target: Target

    static func == (a: MapCameraRequest, b: MapCameraRequest) -> Bool { a.id == b.id }
}

/// Google Maps SDK map for SwiftUI: stops as draggable pins, the route as
/// a line, taps/long-presses/POI taps reported back, optional rider-follow.
struct GoogleMapView: UIViewRepresentable {
    var stops: [MapStop] = []
    var route: [CLLocationCoordinate2D] = []
    var style: PlannerMapStyle = .standard
    var traffic = false
    var camera: MapCameraRequest?
    /// When set, the camera follows the rider, heading-up (pauses for 15 s
    /// after the user moves the map by hand).
    var followLocation: CLLocation?
    var padding = UIEdgeInsets.zero
    var onTap: ((CLLocationCoordinate2D) -> Void)?
    var onLongPress: ((CLLocationCoordinate2D) -> Void)?
    var onPOI: ((String, CLLocationCoordinate2D) -> Void)?
    var onMarkerMoved: ((UUID, CLLocationCoordinate2D) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        if Demo.isActive { return Demo.mapView(closeUp: stops.isEmpty && onTap == nil) }
        let options = GMSMapViewOptions()
        let start = LocationService.shared.lastLocation?.coordinate
            ?? CLLocationCoordinate2D(latitude: 27.7172, longitude: 85.3240)   // Kathmandu
        options.camera = GMSCameraPosition(target: start, zoom: 14)
        let map = GMSMapView(options: options)
        map.isMyLocationEnabled = true
        map.settings.myLocationButton = true
        map.settings.compassButton = true
        map.settings.rotateGestures = true
        map.settings.tiltGestures = true
        map.delegate = context.coordinator
        context.coordinator.sync(map)
        return map
    }

    func updateUIView(_ view: UIView, context: Context) {
        guard let map = view as? GMSMapView else { return }
        context.coordinator.parent = self
        context.coordinator.sync(map)
    }

    final class Coordinator: NSObject, GMSMapViewDelegate {
        var parent: GoogleMapView
        private var markers: [UUID: GMSMarker] = [:]
        private var markerColors: [UUID: UIColor] = [:]
        private var polyline: GMSPolyline?
        private var routeSignature = ""
        private var lastCamera: UUID?
        private var lastStyle: PlannerMapStyle?
        private var lastFollow: Date?
        private var userMovedAt = Date.distantPast

        init(_ parent: GoogleMapView) {
            self.parent = parent
        }

        func sync(_ map: GMSMapView) {
            if lastStyle != parent.style {
                lastStyle = parent.style
                switch parent.style {
                case .standard: map.mapType = .normal; map.mapStyle = nil
                case .dark: map.mapType = .normal; map.mapStyle = try? GMSMapStyle(jsonString: Self.darkStyleJSON)
                case .satellite: map.mapType = .satellite; map.mapStyle = nil
                case .terrain: map.mapType = .terrain; map.mapStyle = nil
                case .hybrid: map.mapType = .hybrid; map.mapStyle = nil
                }
            }
            if map.isTrafficEnabled != parent.traffic { map.isTrafficEnabled = parent.traffic }
            if map.padding != parent.padding { map.padding = parent.padding }
            syncMarkers(map)
            syncRoute(map)

            if let request = parent.camera, request.id != lastCamera {
                lastCamera = request.id
                switch request.target {
                case .fitAll:
                    var bounds = GMSCoordinateBounds()
                    for c in parent.route { bounds = bounds.includingCoordinate(c) }
                    for c in parent.stops.compactMap(\.coordinate) { bounds = bounds.includingCoordinate(c) }
                    if let here = LocationService.shared.lastLocation?.coordinate { bounds = bounds.includingCoordinate(here) }
                    if bounds.isValid {
                        map.animate(with: GMSCameraUpdate.fit(bounds, with: UIEdgeInsets(top: 50, left: 40, bottom: 50, right: 40)))
                    }
                case .focus(let c):
                    map.animate(to: GMSCameraPosition(target: c, zoom: max(map.camera.zoom, 15)))
                }
            }

            if let loc = parent.followLocation, loc.timestamp != lastFollow,
               Date().timeIntervalSince(userMovedAt) > 15 {
                lastFollow = loc.timestamp
                let bearing = loc.course >= 0 && loc.speed > 1.5 ? loc.course : map.camera.bearing
                map.animate(to: GMSCameraPosition(target: loc.coordinate, zoom: 16.5, bearing: bearing, viewingAngle: 35))
            }
        }

        private func syncMarkers(_ map: GMSMapView) {
            let wanted = Set(parent.stops.filter { $0.coordinate != nil }.map(\.id))
            for (id, marker) in markers where !wanted.contains(id) {
                marker.map = nil
                markers[id] = nil
                markerColors[id] = nil
            }
            for (index, stop) in parent.stops.enumerated() {
                guard let c = stop.coordinate else { continue }
                let marker: GMSMarker
                if let existing = markers[stop.id] {
                    marker = existing
                    if existing.position.latitude != c.latitude || existing.position.longitude != c.longitude {
                        existing.position = c
                    }
                } else {
                    marker = GMSMarker(position: c)
                    marker.isDraggable = true
                    marker.userData = stop.id
                    marker.map = map
                    markers[stop.id] = marker
                }
                marker.title = stop.name
                let isDestination = index == parent.stops.count - 1
                marker.snippet = isDestination ? "Destination – drag to move" : "Stop \(index + 1) – drag to move"
                let color: UIColor = isDestination ? .systemRed : .systemOrange
                if markerColors[stop.id] != color {
                    markerColors[stop.id] = color
                    marker.icon = GMSMarker.markerImage(with: color)
                }
            }
        }

        private func syncRoute(_ map: GMSMapView) {
            let r = parent.route
            let signature = r.isEmpty ? "" : "\(r.count)|\(r[0].latitude)|\(r[0].longitude)|\(r[r.count - 1].latitude)|\(r[r.count - 1].longitude)"
            guard signature != routeSignature else { return }
            routeSignature = signature
            polyline?.map = nil
            polyline = nil
            guard r.count > 1 else { return }
            let path = GMSMutablePath()
            for c in r { path.add(c) }
            let line = GMSPolyline(path: path)
            line.strokeWidth = 6
            line.strokeColor = UIColor(red: 0.25, green: 0.6, blue: 1.0, alpha: 1)
            line.map = map
            polyline = line
        }

        // MARK: GMSMapViewDelegate

        func mapView(_ mapView: GMSMapView, didTapAt coordinate: CLLocationCoordinate2D) {
            parent.onTap?(coordinate)
        }

        func mapView(_ mapView: GMSMapView, didLongPressAt coordinate: CLLocationCoordinate2D) {
            parent.onLongPress?(coordinate)
        }

        func mapView(_ mapView: GMSMapView, didTapPOIWithPlaceID placeID: String, name: String,
                     location: CLLocationCoordinate2D) {
            parent.onPOI?(name, location)
        }

        func mapView(_ mapView: GMSMapView, didEndDragging marker: GMSMarker) {
            if let id = marker.userData as? UUID { parent.onMarkerMoved?(id, marker.position) }
        }

        func mapView(_ mapView: GMSMapView, willMove gesture: Bool) {
            if gesture { userMovedAt = Date() }
        }

        func didTapMyLocationButton(for mapView: GMSMapView) -> Bool {
            userMovedAt = .distantPast      // resume following
            return false
        }

        static let darkStyleJSON = """
        [
          {"elementType":"geometry","stylers":[{"color":"#1d1d1f"}]},
          {"elementType":"labels.text.fill","stylers":[{"color":"#c8c8c8"}]},
          {"elementType":"labels.text.stroke","stylers":[{"color":"#1d1d1f"}]},
          {"featureType":"poi","elementType":"geometry","stylers":[{"color":"#262628"}]},
          {"featureType":"road","elementType":"geometry","stylers":[{"color":"#3d3d40"}]},
          {"featureType":"road.arterial","elementType":"geometry","stylers":[{"color":"#4c4c50"}]},
          {"featureType":"road.highway","elementType":"geometry","stylers":[{"color":"#6a6a6e"}]},
          {"featureType":"transit","elementType":"geometry","stylers":[{"color":"#2a2a2c"}]},
          {"featureType":"water","elementType":"geometry","stylers":[{"color":"#0b2540"}]}
        ]
        """
    }
}

/// A recorded ride drawn on a Google map (Maps SDK for iOS – no charge):
/// orange track, green start, red finish, zoomed to fit. Pan and pinch to
/// look closer.
struct RideTrackMapView: UIViewRepresentable {
    var track: [CLLocationCoordinate2D]
    var style: PlannerMapStyle = .standard
    /// Stops on the way (orange pins), e.g. a saved trip's stops.
    var stops: [(CLLocationCoordinate2D, String)] = []
    var startTitle = "Start"
    var endTitle = "Finish"

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        if Demo.isActive { return Demo.mapView(closeUp: false) }
        let options = GMSMapViewOptions()
        let first = track.first ?? CLLocationCoordinate2D(latitude: 27.7172, longitude: 85.3240)
        options.camera = GMSCameraPosition(target: first, zoom: 13)
        let map = GMSMapView(options: options)
        map.settings.compassButton = true
        map.settings.tiltGestures = false
        map.settings.rotateGestures = false
        switch style {
        case .dark: map.mapStyle = try? GMSMapStyle(jsonString: GoogleMapView.Coordinator.darkStyleJSON)
        case .satellite: map.mapType = .satellite
        case .terrain: map.mapType = .terrain
        case .hybrid: map.mapType = .hybrid
        case .standard: break
        }
        context.coordinator.draw(track, on: map, startTitle: startTitle, endTitle: endTitle)
        for (position, title) in stops {
            let pin = GMSMarker(position: position)
            pin.icon = GMSMarker.markerImage(with: .systemOrange)
            pin.title = title
            pin.map = map
        }
        return map
    }

    func updateUIView(_ view: UIView, context: Context) {
        guard let map = view as? GMSMapView else { return }
        context.coordinator.fitIfNeeded(map)
    }

    final class Coordinator {
        private var bounds = GMSCoordinateBounds()
        private var fitted = false

        func draw(_ track: [CLLocationCoordinate2D], on map: GMSMapView, startTitle: String, endTitle: String) {
            guard track.count > 1 else { return }
            let path = GMSMutablePath()
            for c in track {
                path.add(c)
                bounds = bounds.includingCoordinate(c)
            }
            let outline = GMSPolyline(path: path)
            outline.strokeWidth = 8
            outline.strokeColor = UIColor(white: 0, alpha: 0.35)
            outline.map = map
            let line = GMSPolyline(path: path)
            line.strokeWidth = 5
            line.strokeColor = .systemOrange
            line.map = map
            let start = GMSMarker(position: track[0])
            start.icon = GMSMarker.markerImage(with: .systemGreen)
            start.title = startTitle
            start.map = map
            let end = GMSMarker(position: track[track.count - 1])
            end.icon = GMSMarker.markerImage(with: .systemRed)
            end.title = endTitle
            end.map = map
            // The view has no size yet; fit once SwiftUI has laid it out.
            DispatchQueue.main.async { [weak self, weak map] in
                guard let self, let map else { return }
                self.fitIfNeeded(map)
            }
        }

        func fitIfNeeded(_ map: GMSMapView) {
            guard !fitted, bounds.isValid, map.bounds.width > 0, map.bounds.height > 0 else { return }
            fitted = true
            map.moveCamera(GMSCameraUpdate.fit(bounds, with: UIEdgeInsets(top: 36, left: 28, bottom: 36, right: 28)))
        }
    }
}
