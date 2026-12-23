import SwiftUI
import SwiftData
import UIKit
import CoreLocation

/// Demo mode for README / App Store screenshots.
///
/// Only switched on by the launch argument `-MotoDeckDemo` (the GitHub
/// "Screenshots" workflow passes it to the iPhone simulator); a normal launch
/// never sees it. In demo mode the app uses an in-memory store filled with
/// invented data, so nothing is read from or written to real ride data, and
/// Google's live map is replaced by still pictures from `Documents/Demo/`
/// (`map-route.png`: the whole route, `map-nav.png`: a close-up for the live
/// ride screen). `-demoScreen <name>` opens one screen (see `DemoScreen`).
enum Demo {
    static let isActive: Bool = ProcessInfo.processInfo.arguments.contains("-MotoDeckDemo")

    static let screen: DemoScreen? = {
        guard isActive else { return nil }
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demoScreen"), i + 1 < args.count else { return nil }
        return DemoScreen(rawValue: args[i + 1])
    }()

    // MARK: Map pictures

    private static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Demo")
    }

    static func picture(_ name: String) -> UIImage? {
        for ext in ["png", "jpg", "jpeg"] {
            if let image = UIImage(contentsOfFile: folder.appendingPathComponent("\(name).\(ext)").path) { return image }
        }
        return nil
    }

    /// Stands in for a Google map: the picture, filling the frame.
    static func mapView(closeUp: Bool) -> UIView {
        let image = closeUp ? (picture("map-nav") ?? picture("map-route")) : picture("map-route")
        let view = UIImageView(image: image)
        view.contentMode = .scaleAspectFill
        view.clipsToBounds = true
        view.backgroundColor = UIColor(red: 0.13, green: 0.15, blue: 0.19, alpha: 1)
        return view
    }

    // MARK: Settings (written once at launch; the simulator is thrown away afterwards)

    static func prepareDefaults() {
        guard isActive else { return }
        let d = UserDefaults.standard
        d.set(AppInfo.termsVersion, forKey: "acceptedTermsVersion")
        d.set("Aarav", forKey: SettingsKey.riderName)
        d.set("Rs", forKey: SettingsKey.currency)
        d.set(true, forKey: SettingsKey.hasDash)
        d.set(false, forKey: SettingsKey.walletLock)
        d.set(false, forKey: SettingsKey.voiceGuidance)
        d.set("RE_1234_250101", forKey: SettingsKey.dashSSID)
        d.set(MaintenanceItem.suggestionsVersion, forKey: "maintenanceSuggestionsVersion")
    }

    // MARK: The demo route (Kathmandu → Bandipur → Pokhara)

    static let routeStops = ["27.9380, 84.4067", "28.2096, 83.9590"]
    static let routeNames = ["Bandipur", "Pokhara Lakeside"]

    static let plannedRoute: PlannedRoute = {
        let points = Polyline.decode(DemoRouteData.polyline)
        var cumulative: [Double] = [0]
        cumulative.reserveCapacity(points.count)
        for i in 1..<max(points.count, 1) {
            cumulative.append(cumulative[i - 1] + Geo.distance(points[i - 1], points[i]))
        }
        let steps: [RouteStep] = DemoRouteData.steps.map { step in
            RouteStep(instruction: step.0, maneuver: Maneuver(rawValue: step.1) ?? .straight,
                      startDistance: step.2, length: step.3)
        }
        let total = cumulative.last ?? DemoRouteData.distanceMeters
        return PlannedRoute(points: points, cumulative: cumulative, steps: steps,
                            legEndDistances: DemoRouteData.legEnds, distanceMeters: total,
                            durationSeconds: 6 * 3600 + 25 * 60, stops: routeStops,
                            travelMode: "TWO_WHEELER", names: routeNames,
                            createdAt: Date(), origin: points.first)
    }()

    static var plannerStops: [MapStop] {
        zip(routeStops, routeNames).map { query, name in
            let parts = query.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            let coordinate = parts.count == 2 ? CLLocationCoordinate2D(latitude: parts[0], longitude: parts[1]) : nil
            return MapStop(name: name, query: query, coordinate: coordinate)
        }
    }

    // MARK: Live ride state (navigation and dash screens)

    static func applyLiveState(_ model: AppModel) {
        guard let screen, screen.showsLiveRide else { return }
        model.activeStops = routeNames
        model.activeQueries = routeStops
        model.selectedTab = screen.tab
        model.recorder.demoShow(start: Date().addingTimeInterval(-(2 * 3600 + 14 * 60)),
                                distanceMeters: 86_400, speedKmh: 47, maxSpeedKmh: 82,
                                movingSeconds: 2 * 3600 + 1 * 60)
        let snapshot = NavSnapshot(maneuver: .right, instruction: "Turn right onto Prithvi Highway",
                                   distanceToTurn: 650, remainingMeters: 130_700, remainingSeconds: 3 * 3600 + 50 * 60,
                                   offRoute: false, arrived: false, destinationName: "Pokhara Lakeside")
        model.nav.demoShow(route: plannedRoute, snapshot: snapshot)
        model.dash.demoConnected()
    }

    // MARK: Demo data

    static func seed(_ context: ModelContext) {
        let now = Date()
        func daysAgo(_ days: Double, hour: Int = 9, minute: Int = 0) -> Date {
            let day = now.addingTimeInterval(-days * 86_400)
            return Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        }

        let odometer: Double = 12_480
        context.insert(Bike(name: "Snow Leopard", modelName: "Himalayan 450", odometerKm: odometer, tankLiters: 17))

        // Rides
        context.insert(pokharaRide(start: daysAgo(17, hour: 6, minute: 30)))
        let rides: [(String, Double, Double, Double, Double, Double, Double, Int, Int)] = [
            // title, days ago, km, total min, moving min, max km/h, climb m, hour, minute
            ("Evening ring road", 1, 27.5, 58, 49, 68, 120, 18, 20),
            ("Nagarkot sunrise", 3, 33.8, 72, 61, 71, 840, 5, 10),
            ("Dhulikhel & Namobuddha loop", 9, 78.4, 185, 151, 84, 1_620, 7, 45),
            ("Kulekhani reservoir", 24, 102.6, 260, 208, 76, 2_110, 7, 0),
            ("Chandragiri hills", 31, 41.2, 104, 82, 69, 960, 8, 15),
        ]
        for r in rides {
            let start = daysAgo(r.1, hour: r.7, minute: r.8)
            context.insert(Ride(title: r.0, startDate: start, endDate: start.addingTimeInterval(r.3 * 60),
                                distanceMeters: r.2 * 1000, movingSeconds: r.4 * 60, maxSpeedKmh: r.5,
                                elevationGainMeters: r.6, destination: r.0))
        }

        // Maintenance: the usual list, at different stages
        let lastService: Double = 8_100
        for item in MaintenanceItem.defaults(odometer: odometer) {
            switch item.name {
            case "Chain clean & lube": item.lastDoneKm = 12_120; item.lastDoneDate = daysAgo(6)
            case "Chain slack check": item.lastDoneKm = 11_700; item.lastDoneDate = daysAgo(20)
            case "Clutch cable": item.lastDoneKm = 11_900; item.lastDoneDate = daysAgo(14)
            case "Tyre pressure check": item.lastDoneKm = 12_300; item.lastDoneDate = daysAgo(12)
            case "Spark plug", "Coolant", "Throttle body", "Brake fluid", "Air filter":
                item.lastDoneKm = 0; item.lastDoneDate = daysAgo(330)
            default: item.lastDoneKm = lastService; item.lastDoneDate = daysAgo(150)
            }
            context.insert(item)
        }

        // Service history
        context.insert(ServiceRecord(date: daysAgo(330), odometerKm: 3_050, title: "First service",
                                     workshop: "Authorised service centre, Kathmandu", cost: 2_850,
                                     notes: "Oil change, general check"))
        context.insert(ServiceRecord(date: daysAgo(150), odometerKm: lastService, title: "Periodic service",
                                     workshop: "Authorised service centre, Kathmandu", cost: 4_650,
                                     notes: "Engine oil and filter, chain adjusted, brake pads checked"))
        context.insert(ServiceRecord(date: daysAgo(60), odometerKm: 10_900, title: "New rear tyre",
                                     workshop: "Tyre shop, Kalimati", cost: 9_800, notes: ""))

        // Fuel: about 29–31 km/L
        let fills: [(Double, Double, Double, String)] = [
            // days ago, odometer, price, station
            (170, 9_180, 174, "Balaju"), (152, 9_520, 174, "Kalanki"), (131, 9_870, 176, "Koteshwor"),
            (110, 10_240, 176, "Balaju"), (88, 10_610, 176, "Satdobato"), (63, 10_960, 178, "Kalanki"),
            (41, 11_330, 178, "Koteshwor"), (18, 11_700, 178, "Mugling"), (16, 11_930, 178, "Pokhara Lakeside"),
            (4, 12_310, 176, "Satdobato"),
        ]
        var previousOdo: Double = 8_830
        for (i, f) in fills.enumerated() {
            let kmPerLiter: Double = [29.4, 30.8, 29.9, 31.2, 30.1, 29.6, 30.5, 28.7, 30.9, 30.2][i]
            let liters = ((f.1 - previousOdo) / kmPerLiter * 10).rounded() / 10
            context.insert(FuelEntry(date: daysAgo(f.0, hour: 8 + i % 9), odometerKm: f.1, liters: liters,
                                     pricePerLiter: f.2, isFullTank: true, station: f.3))
            previousOdo = f.1
        }

        // Other spending
        let expenses: [(Double, ExpenseCategory, Double, String)] = [
            (205, .insurance, 7_800, "Third-party + own damage, one year"),
            (190, .tax, 5_500, "Yearly vehicle tax"),
            (120, .gear, 18_500, "Riding jacket"),
            (70, .accessories, 6_200, "Auxiliary lights"),
            (30, .parts, 950, "Chain lube"),
            (17, .toll, 300, "Parking in Pokhara"),
            (2, .other, 400, "Bike wash"),
            (1, .toll, 100, "Parking, Durbar Marg"),
        ]
        for e in expenses {
            context.insert(Expense(date: daysAgo(e.0, hour: 12), category: e.1, amount: e.2, note: e.3))
        }

        // Trips
        let pokhara = Trip(name: "Pokhara via Bandipur", plannedDate: daysAgo(17, hour: 6, minute: 30),
                           stops: routeStops, notes: "Lunch in Bandipur bazaar. Fill up in Mugling.")
        pokhara.stopNames = routeNames
        pokhara.offlineRoute = SavedRoute(plannedRoute).data
        pokhara.offlineSavedAt = daysAgo(18, hour: 20)
        context.insert(pokhara)
        let mustang = Trip(name: "Upper Mustang loop", plannedDate: now.addingTimeInterval(45 * 86_400),
                           stops: ["Beni", "Jomsom", "Muktinath", "Lo Manthang"],
                           notes: "Restricted-area permit for Upper Mustang. Carry spare tube.")
        context.insert(mustang)
        let rara = Trip(name: "Rara Lake expedition", plannedDate: now.addingTimeInterval(120 * 86_400),
                        stops: ["Nepalgunj", "Surkhet", "Jumla", "Rara Lake"], notes: "")
        context.insert(rara)

        // Documents
        let year: Double = 365 * 86_400
        context.insert(DocumentItem(kind: .license, title: "", number: "01-06-00012345",
                                    expiryDate: now.addingTimeInterval(3.2 * year)))
        context.insert(DocumentItem(kind: .bluebook, title: "", number: "Bagmati 01-001 Pa 1234",
                                    expiryDate: now.addingTimeInterval(200 * 86_400)))
        context.insert(DocumentItem(kind: .insurance, title: "", number: "MC-2026-004512",
                                    expiryDate: now.addingTimeInterval(28 * 86_400)))
        context.insert(DocumentItem(kind: .pollution, title: "Pollution test", number: "",
                                    expiryDate: now.addingTimeInterval(95 * 86_400)))

        // People and places
        context.insert(EmergencyContact(name: "Sita (sister)", phone: "9800000001"))
        context.insert(EmergencyContact(name: "Bikash (riding buddy)", phone: "9800000002"))
        context.insert(SavedPlace(name: "Home", latitude: 27.6790, longitude: 85.3170, sortOrder: 0))
        context.insert(SavedPlace(name: "Office", address: "Lazimpat, Kathmandu",
                                  latitude: 27.7215, longitude: 85.3200, sortOrder: 1))
        context.insert(SavedPlace(name: "Nagarkot viewpoint", latitude: 27.7172, longitude: 85.5200, sortOrder: 2))

        try? context.save()
    }

    /// The Pokhara ride with a full GPS track: real road shape, made-up
    /// speeds and heights (Kathmandu 1,340 m → Nagdhunga pass → Mugling 250 m →
    /// Bandipur 1,000 m → Pokhara 830 m) and a lunch stop.
    private static func pokharaRide(start: Date) -> Ride {
        let route = plannedRoute
        var track: [TrackPoint] = []
        track.reserveCapacity(route.points.count)
        var t = start.timeIntervalSince1970
        var moving: Double = 0
        var top: Double = 0
        var climb: Double = 0
        var lastAlt = altitude(km: 0)
        for (i, p) in route.points.enumerated() {
            let km = route.cumulative[i] / 1000
            let kmh = speed(km: km, index: i)
            if i > 0 {
                let seconds = (route.cumulative[i] - route.cumulative[i - 1]) / (kmh / 3.6)
                t += seconds
                moving += seconds
                if km > 107.5 && route.cumulative[i - 1] / 1000 <= 107.5 { t += 45 * 60 }  // lunch, Mugling
            }
            top = max(top, kmh)
            let alt = altitude(km: km)
            climb += max(0, alt - lastAlt)
            lastAlt = alt
            track.append(TrackPoint(lat: p.latitude, lon: p.longitude, alt: alt, speed: kmh / 3.6, t: t))
        }
        let end = Date(timeIntervalSince1970: t)
        return Ride(title: "Pokhara via Bandipur", startDate: start, endDate: end,
                    distanceMeters: route.distanceMeters, movingSeconds: moving, maxSpeedKmh: top.rounded(),
                    elevationGainMeters: climb.rounded(), destination: "Pokhara Lakeside", track: track)
    }

    private static let altitudeAnchors: [(Double, Double)] = [
        (0, 1_340), (5, 1_345), (12, 1_420), (14.5, 1_490), (18, 1_300), (26, 950), (40, 680), (55, 520),
        (70, 380), (90, 320), (107, 250), (120, 300), (132, 360), (136, 700), (140.8, 1_010), (145, 720),
        (149.3, 380), (165, 360), (185, 420), (200, 600), (212, 800), (217.5, 830),
    ]

    private static func altitude(km: Double) -> Double {
        var base: Double = altitudeAnchors.last?.1 ?? 0
        for i in 1..<altitudeAnchors.count where km <= altitudeAnchors[i].0 {
            let a = altitudeAnchors[i - 1]
            let b = altitudeAnchors[i]
            let f: Double = (km - a.0) / max(b.0 - a.0, 0.001)
            base = a.1 + (b.1 - a.1) * f
            break
        }
        let wiggle: Double = 6 * sin(km * 1.7) + 3 * sin(km * 5.3)
        return base + wiggle
    }

    private static func speed(km: Double, index: Int) -> Double {
        let base: Double
        if km < 14 { base = 24 }                                // city and the climb out
        else if km > 132 && km < 150 { base = 27 }              // Bandipur road
        else if km > 211 { base = 26 }                          // Pokhara
        else { base = 46 }
        let wiggle: Double = 9 * sin(Double(index) * 0.37) + 5 * sin(Double(index) * 1.13)
        return max(12, min(84, base + wiggle))
    }
}

/// One screen to open in demo mode (`-demoScreen <rawValue>`).
enum DemoScreen: String, CaseIterable {
    case home, planner, navigation, garage, spending, rides, rideDetail, rideCard
    case trips, tripDetail, dash, dashTests, wallet, sos, more

    var tab: Int {
        switch self {
        case .home: return 0
        case .planner, .navigation, .rides, .rideDetail, .rideCard: return 1
        case .garage, .spending: return 2
        case .trips, .tripDetail: return 3
        case .dash, .dashTests, .wallet, .sos, .more: return 4
        }
    }

    /// Screens pushed on the tab's navigation stack, in order.
    var path: [DemoDestination] {
        switch self {
        case .spending: return [.spending]
        case .rides: return [.rideHistory]
        case .rideDetail, .rideCard: return [.rideHistory, .rideDetail]
        case .tripDetail: return [.tripDetail]
        case .dash: return [.dash]
        case .dashTests: return [.dash, .dashTests]
        case .wallet: return [.wallet]
        case .sos: return [.sos]
        default: return []
        }
    }

    var showsLiveRide: Bool { self == .navigation || self == .dash || self == .dashTests }

    static func path(forTab tab: Int) -> [DemoDestination] {
        guard let screen = Demo.screen, screen.tab == tab else { return [] }
        return screen.path
    }
}

enum DemoDestination: Hashable {
    case rideHistory, rideDetail, tripDetail, spending, dash, dashTests, wallet, sos
}

/// The real screen for a demo destination.
struct DemoDestinationView: View {
    let destination: DemoDestination
    @Query(sort: \Ride.startDate, order: .reverse) private var rides: [Ride]
    @Query(sort: \Trip.plannedDate) private var trips: [Trip]

    init(_ destination: DemoDestination) {
        self.destination = destination
    }

    var body: some View {
        switch destination {
        case .rideHistory: RideHistoryView()
        case .rideDetail:
            if let ride = rides.first(where: { !$0.track.isEmpty }) ?? rides.first { RideDetailView(ride: ride) }
        case .tripDetail:
            if let trip = trips.first(where: { $0.offlineRoute != nil }) ?? trips.first { TripDetailView(trip: trip) }
        case .spending: SpendingView()
        case .dash: DashView()
        case .dashTests: DashTestsView()
        case .wallet: WalletView()
        case .sos: SOSView()
        }
    }
}

extension View {
    /// Lets a tab's NavigationStack open demo screens; does nothing outside demo mode.
    func demoDestinations() -> some View {
        navigationDestination(for: DemoDestination.self) { DemoDestinationView($0) }
    }
}
