import Foundation
import CoreLocation

/// The nearest fuel station for the dash map, only while the dash's fuel
/// range is at or below the rider's low fuel limit. Google is asked for the
/// 20 nearest stations once, then again only after riding far enough that a
/// closer one could be missing. Main thread only.
final class FuelFinder {
    struct Nearest {
        let coordinate: CLLocationCoordinate2D
        let meters: Double              // straight line
    }

    typealias Search = (CLLocationCoordinate2D) async throws -> [PlaceResult]

    /// Leaves room for the rider's own searches in Google's free 5,000.
    static let monthlyStop = GoogleAPI.places.freePerMonth * 8 / 10
    /// Shown until the range is this far above the limit again (the dash's
    /// figure goes up and down a little).
    static let margin = 5

    private let search: Search
    private let log: (String) -> Void
    private var low = false
    private var stations: [PlaceResult] = []
    private var center: CLLocationCoordinate2D?
    /// Every station within this distance of `center` is known.
    private var knownRadius: Double = 0
    private var nextTry = Date.distantPast
    private var searching = false

    init(search: @escaping Search = PlacesAPI.fuelStations, log: @escaping (String) -> Void = { _ in }) {
        self.search = search
        self.log = log
    }

    /// Low range, with the margin so the box doesn't blink.
    static func isLow(range: Int?, limit: Int, wasLow: Bool) -> Bool {
        guard let range, limit > 0 else { return false }
        return range <= limit + (wasLow ? margin : 0)
    }

    /// The station to show, or nil. `range` nil = not heard on this connection.
    func update(range: Int?, limit: Int, here: CLLocationCoordinate2D?, now: Date = Date()) -> Nearest? {
        low = Self.isLow(range: range, limit: limit, wasLow: low)
        guard low, let here else { return nil }
        let nearest = Self.nearest(stations, to: here)
        if needsSearch(here: here, nearest: nearest, now: now) { startSearch(here, now: now) }
        return nearest
    }

    static func nearest(_ list: [PlaceResult], to here: CLLocationCoordinate2D) -> Nearest? {
        var best: Nearest?
        for place in list {
            let meters = distance(place.coordinate, here)
            if best == nil || meters < best!.meters { best = Nearest(coordinate: place.coordinate, meters: meters) }
        }
        return best
    }

    private static func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    private func needsSearch(here: CLLocationCoordinate2D, nearest: Nearest?, now: Date) -> Bool {
        guard !searching, now >= nextTry else { return false }
        guard let center else { return true }
        let moved = Self.distance(center, here)
        return moved > 2_000 && moved + (nearest?.meters ?? 0) > knownRadius
    }

    private func startSearch(_ here: CLLocationCoordinate2D, now: Date) {
        guard ApiUsage.count(.places, month: ApiUsage.thisMonth) < Self.monthlyStop else {
            nextTry = now.addingTimeInterval(3_600)
            log("Fuel stations: not searched, monthly limit of \(Self.monthlyStop) place searches reached")
            return
        }
        searching = true
        Task { @MainActor [weak self, search] in
            do {
                let found = try await search(here)
                self?.finish(found, at: here, now: now)
            } catch {
                self?.searching = false
                self?.nextTry = now.addingTimeInterval(120)
                self?.log("Fuel stations: search failed (\(error.localizedDescription)), next try in 2 min")
            }
        }
    }

    private func finish(_ found: [PlaceResult], at here: CLLocationCoordinate2D, now: Date) {
        searching = false
        nextTry = now.addingTimeInterval(60)
        stations = found
        center = here
        // A full page ends at its farthest station; a short one holds all
        // there are around here.
        let farthest = found.map { Self.distance($0.coordinate, here) }.max() ?? 0
        knownRadius = found.count >= PlacesAPI.fuelPageSize ? farthest : max(10_000, farthest)
        let nearest = Self.nearest(found, to: here).map { String(format: ", nearest %.0f m", $0.meters) } ?? ""
        log("Fuel stations: \(found.count) found" + nearest)
    }
}
