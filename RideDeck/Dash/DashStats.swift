import Foundation
import SwiftUI
import SwiftData

/// One item the rider can put on the dash's Ride stats screen.
enum DashStat: String, CaseIterable, Identifiable {
    case speed, tripKm, rideTime, avgSpeed, phoneTime, phoneBattery
    case fuelRange, altitude, climb, topSpeed, distanceLeft, arrival, nextStop, odometer, serviceDue

    var id: String { rawValue }

    /// The screen as it was before items could be chosen.
    static let defaultBig: DashStat = .speed
    static let defaultSmall: [DashStat] = [.tripKm, .rideTime, .avgSpeed, .phoneTime, .phoneBattery]
    static let maxSmall = 6

    /// Name in the settings list.
    var title: String {
        switch self {
        case .speed: return "Speed"
        case .tripKm: return "Trip distance"
        case .rideTime: return "Ride time"
        case .avgSpeed: return "Average speed"
        case .phoneTime: return "Phone time"
        case .phoneBattery: return "Phone battery"
        case .fuelRange: return "Fuel range (from the dash)"
        case .altitude: return "Altitude"
        case .climb: return "Climbed this ride"
        case .topSpeed: return "Top speed this ride"
        case .distanceLeft: return "Distance to destination"
        case .arrival: return "Arrival time"
        case .nextStop: return "Next stop"
        case .odometer: return "Odometer"
        case .serviceDue: return "Next service due"
        }
    }

    /// Value and small label as drawn on the dash. "–" when unknown
    /// (no navigation, no dash fuel reading yet, weak GPS height…).
    func display(_ d: DashFrameData) -> (value: String, label: String) {
        let none = "–"
        switch self {
        case .speed:
            return ("\(Int(d.speedKmh.rounded()))", "km/h")
        case .tripKm:
            return (String(format: "%.1f", d.tripKm), "trip km")
        case .rideTime:
            return (Fmt.duration(d.rideSeconds), "ride time")
        case .avgSpeed:
            return (String(format: "%.0f", d.averageKmh), "avg km/h")
        case .phoneTime:
            return (Fmt.clock(Date()), "phone time")
        case .phoneBattery:
            return ("\(d.phoneBattery)%", "phone battery")
        case .fuelRange:
            return (d.fuelRangeKm.map { "\($0) km" } ?? none, "fuel range")
        case .altitude:
            return (d.altitude.map { Self.metres($0) } ?? none, "altitude")
        case .climb:
            return (Self.metres(d.climbMeters), "climbed")
        case .topSpeed:
            return (String(format: "%.0f", d.topSpeedKmh), "top km/h")
        case .distanceLeft:
            return (d.nav.map { Fmt.distance($0.remainingMeters) } ?? none, "to destination")
        case .arrival:
            return (d.nav.map { Fmt.clock($0.eta) } ?? none, "arrive")
        case .nextStop:
            let name = d.nav?.nextStopName ?? ""
            return (name.isEmpty ? none : name, "next stop")
        case .odometer:
            // The Garage adds a ride's km when it is saved; show it live meanwhile.
            let live: Double? = d.odometerKm.map { $0 + (AppSettings.autoOdometer ? d.tripKm : 0) }
            return (live.map { Self.wholeKm($0) } ?? none, "odometer")
        case .serviceDue:
            guard let km = d.serviceDueKm else { return (none, "next service") }
            let label = d.serviceDueName.isEmpty ? "next service" : d.serviceDueName
            return (km < 0 ? "\(Self.wholeKm(-km)) over" : "in " + Self.wholeKm(km), label)
        }
    }

    private static func metres(_ m: Double) -> String {
        let rounded: Int = Int(m.rounded())
        return rounded.formatted() + " m"
    }

    private static func wholeKm(_ km: Double) -> String {
        let rounded: Int = Int(km.rounded())
        return rounded.formatted() + " km"
    }

    // MARK: Chosen layout (settings)

    static var chosenBig: DashStat {
        DashStat(rawValue: UserDefaults.standard.string(forKey: SettingsKey.dashStatsBig) ?? "") ?? defaultBig
    }

    static var chosenSmall: [DashStat] {
        guard let list = UserDefaults.standard.string(forKey: SettingsKey.dashStatsSmall) else { return defaultSmall }
        return Array(list.split(separator: ",").compactMap { DashStat(rawValue: String($0)) }.prefix(maxSmall))
    }
}


/// Invisible helper in the root view: keeps the dash's Ride stats screen
/// up to date with the Garage (odometer, nearest maintenance item).
struct DashGarageFeed: View {
    @EnvironmentObject private var dash: DashController
    @Query private var bikes: [Bike]
    @Query private var maintenance: [MaintenanceItem]

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onAppear(perform: push)
            .onChange(of: key) { _, _ in push() }
    }

    /// Changes whenever something shown on the dash would change.
    private var key: String {
        let odo: Double = bikes.first?.odometerKm ?? -1
        let due = maintenance.map { "\($0.name)|\($0.remainingKm(odometer: odo) ?? 0)" }.joined(separator: ";")
        return "\(odo)#\(due)#\(bikes.first?.name ?? "")"
    }

    private func push() {
        guard let bike = bikes.first else {
            dash.setGarage(bikeName: "", odometerKm: nil, serviceDueKm: nil, serviceName: "")
            return
        }
        let odo: Double = bike.odometerKm
        var nearest: (name: String, km: Double)?
        for item in maintenance {
            guard let km = item.remainingKm(odometer: odo) else { continue }
            if nearest == nil || km < nearest!.km { nearest = (item.name, km) }
        }
        dash.setGarage(bikeName: bike.name, odometerKm: odo, serviceDueKm: nearest?.km, serviceName: nearest?.name ?? "")
    }
}
