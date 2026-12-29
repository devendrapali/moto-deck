import Foundation
import SwiftData
import CoreLocation

// MARK: - Bike

@Model
final class Bike {
    var name: String
    var modelName: String
    var odometerKm: Double
    var tankLiters: Double
    @Attribute(.externalStorage) var photo: Data?
    var createdAt: Date

    init(name: String = "My Himalayan", modelName: String = "Himalayan 450",
         odometerKm: Double = 0, tankLiters: Double = 17) {
        self.name = name
        self.modelName = modelName
        self.odometerKm = odometerKm
        self.tankLiters = tankLiters
        self.photo = nil
        self.createdAt = Date()
    }
}

// MARK: - Rides

struct TrackPoint: Codable, Hashable {
    var lat: Double
    var lon: Double
    var alt: Double
    var speed: Double      // m/s
    var t: Double          // seconds since 1970
}

@Model
final class Ride {
    var title: String
    var startDate: Date
    var endDate: Date
    var distanceMeters: Double
    var movingSeconds: Double
    var maxSpeedKmh: Double
    var elevationGainMeters: Double
    var notes: String
    var destination: String
    @Attribute(.externalStorage) var trackData: Data?

    init(title: String, startDate: Date, endDate: Date, distanceMeters: Double,
         movingSeconds: Double, maxSpeedKmh: Double, elevationGainMeters: Double,
         destination: String = "", track: [TrackPoint] = []) {
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.distanceMeters = distanceMeters
        self.movingSeconds = movingSeconds
        self.maxSpeedKmh = maxSpeedKmh
        self.elevationGainMeters = elevationGainMeters
        self.notes = ""
        self.destination = destination
        self.trackData = try? JSONEncoder().encode(track)
    }

    var track: [TrackPoint] {
        guard let trackData else { return [] }
        return (try? JSONDecoder().decode([TrackPoint].self, from: trackData)) ?? []
    }

    var distanceKm: Double { distanceMeters / 1000 }
    var totalSeconds: Double { endDate.timeIntervalSince(startDate) }
    var averageSpeedKmh: Double {
        movingSeconds > 0 ? (distanceMeters / movingSeconds) * 3.6 : 0
    }
}

// MARK: - Maintenance

@Model
final class MaintenanceItem {
    var uid: UUID
    var name: String
    var intervalKm: Double      // 0 = not based on distance
    var intervalDays: Int       // 0 = not based on time
    var lastDoneKm: Double
    var lastDoneDate: Date
    var notes: String
    var kmReminderSent: Bool

    init(name: String, intervalKm: Double, intervalDays: Int,
         lastDoneKm: Double = 0, lastDoneDate: Date = Date(), notes: String = "") {
        self.uid = UUID()
        self.name = name
        self.intervalKm = intervalKm
        self.intervalDays = intervalDays
        self.lastDoneKm = lastDoneKm
        self.lastDoneDate = lastDoneDate
        self.notes = notes
        self.kmReminderSent = false
    }

    func remainingKm(odometer: Double) -> Double? {
        guard intervalKm > 0 else { return nil }
        return lastDoneKm + intervalKm - odometer
    }

    var dueDate: Date? {
        guard intervalDays > 0 else { return nil }
        return Calendar.current.date(byAdding: .day, value: intervalDays, to: lastDoneDate)
    }

    /// 0...1+ ; 1 means due now.
    func progress(odometer: Double) -> Double {
        var p: Double = 0
        if intervalKm > 0 {
            p = max(p, (odometer - lastDoneKm) / intervalKm)
        }
        if intervalDays > 0 {
            let days = Date().timeIntervalSince(lastDoneDate) / 86_400
            p = max(p, days / Double(intervalDays))
        }
        return max(0, p)
    }

    /// A suggested item: a starting point the owner edits in the app.
    struct Suggestion {
        var name: String
        var intervalKm: Double
        var intervalDays: Int
        var notes: String
    }

    /// Bump when `suggestions` gains items, so existing installs get them once.
    static let suggestionsVersion = 2

    /// The owner's workshop services every 5,000 km or 6 months (the manual
    /// says 10,000 km / 12 months). Longer intervals are from the Himalayan 450
    /// owner's manual, "Periodical maintenance". All editable per item.
    static let suggestions: [Suggestion] = [
        Suggestion(name: "Periodic service", intervalKm: 5_000, intervalDays: 182,
                   notes: "Regular workshop service. The manual says 10,000 km / 12 months."),
        Suggestion(name: "Engine oil", intervalKm: 5_000, intervalDays: 182,
                   notes: "Replace. Check the level every 1,000 km and top up."),
        Suggestion(name: "Engine oil filter", intervalKm: 5_000, intervalDays: 182,
                   notes: "Replace with the engine oil."),
        Suggestion(name: "Spark plug", intervalKm: 40_000, intervalDays: 1_460,
                   notes: "Replace. Manual: inspect at 20,000 km, replace at 40,000 km / 48 months."),
        Suggestion(name: "Air filter", intervalKm: 10_000, intervalDays: 365,
                   notes: "Replace the element and cover O-ring. Replace sooner after dusty riding."),
        Suggestion(name: "Air filter clean", intervalKm: 5_000, intervalDays: 0,
                   notes: "Clean more often in dusty conditions."),
        Suggestion(name: "Coolant", intervalKm: 30_000, intervalDays: 1_095,
                   notes: "Replace. Check the expansion tank level every 1,000 km and top up."),
        Suggestion(name: "Throttle body", intervalKm: 40_000, intervalDays: 1_460,
                   notes: "Clean with a dry microfibre cloth only. The manual prohibits throttle body cleaners or solvents."),
        Suggestion(name: "Clutch cable", intervalKm: 1_000, intervalDays: 0,
                   notes: "Adjust lever free play every 1,000 km; inspect at each service. Lubricate the lever pivots."),
        Suggestion(name: "Brake pads", intervalKm: 5_000, intervalDays: 182,
                   notes: "Inspect front and rear at each service; replace when worn."),
        Suggestion(name: "Brake fluid", intervalKm: 20_000, intervalDays: 730,
                   notes: "Replace front and rear (manual: every 20,000 km / 24 months)."),
        Suggestion(name: "Chain and sprocket", intervalKm: 5_000, intervalDays: 182,
                   notes: "Inspect wear at each service; replace chain and sprockets together when worn."),
        Suggestion(name: "Chain clean & lube", intervalKm: 500, intervalDays: 0,
                   notes: "Also after riding in wet, dusty or muddy conditions."),
        Suggestion(name: "Chain slack check", intervalKm: 1_000, intervalDays: 0, notes: ""),
        Suggestion(name: "Tyre pressure check", intervalKm: 0, intervalDays: 14, notes: ""),
    ]

    static func defaults(odometer: Double) -> [MaintenanceItem] {
        suggestions.map { make($0, odometer: odometer) }
    }

    private static func make(_ s: Suggestion, odometer: Double) -> MaintenanceItem {
        MaintenanceItem(name: s.name, intervalKm: s.intervalKm, intervalDays: s.intervalDays,
                        lastDoneKm: odometer, notes: s.notes)
    }

    /// For installs seeded with an older list: returns the suggested items
    /// whose names aren't in the list yet (nothing is removed or renamed),
    /// and moves items still on an old default interval to the new one.
    static func upgrade(existing: [MaintenanceItem], odometer: Double) -> [MaintenanceItem] {
        // Old defaults that were never edited: name → (old km, old days).
        let oldDefaults: [String: (Double, Int)] = [
            "periodic service": (10_000, 365),
            "engine oil & filter": (10_000, 365),
            "brake fluid": (0, 730),
            "coolant": (0, 730),
        ]
        let byName: [String: Suggestion] = Dictionary(
            suggestions.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        for item in existing {
            let key: String = item.name.trimmingCharacters(in: .whitespaces).lowercased()
            guard let old = oldDefaults[key], item.intervalKm == old.0, item.intervalDays == old.1 else { continue }
            let target: Suggestion? = key == "engine oil & filter" ? byName["engine oil"] : byName[key]
            guard let target else { continue }
            item.intervalKm = target.intervalKm
            item.intervalDays = target.intervalDays
            item.kmReminderSent = false
        }
        let have = Set(existing.map { $0.name.trimmingCharacters(in: .whitespaces).lowercased() })
        return suggestions
            .filter { !have.contains($0.name.lowercased()) }
            .map { make($0, odometer: odometer) }
    }
}

@Model
final class ServiceRecord {
    var date: Date
    var odometerKm: Double
    var title: String
    var workshop: String
    var cost: Double
    var notes: String

    init(date: Date = Date(), odometerKm: Double = 0, title: String = "Service",
         workshop: String = "", cost: Double = 0, notes: String = "") {
        self.date = date
        self.odometerKm = odometerKm
        self.title = title
        self.workshop = workshop
        self.cost = cost
        self.notes = notes
    }
}

// MARK: - Fuel & spending

@Model
final class FuelEntry {
    var date: Date
    var odometerKm: Double
    var liters: Double
    var pricePerLiter: Double
    var isFullTank: Bool
    var station: String

    init(date: Date = Date(), odometerKm: Double = 0, liters: Double = 0,
         pricePerLiter: Double = 0, isFullTank: Bool = true, station: String = "") {
        self.date = date
        self.odometerKm = odometerKm
        self.liters = liters
        self.pricePerLiter = pricePerLiter
        self.isFullTank = isFullTank
        self.station = station
    }

    var totalCost: Double { liters * pricePerLiter }
}

enum ExpenseCategory: String, CaseIterable, Identifiable {
    case parts = "Parts"
    case gear = "Riding gear"
    case insurance = "Insurance"
    case tax = "Tax & renewal"
    case accessories = "Accessories"
    case toll = "Tolls & parking"
    case other = "Other"
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .parts: return "gearshape.2"
        case .gear: return "shield.lefthalf.filled"
        case .insurance: return "checkmark.shield"
        case .tax: return "building.columns"
        case .accessories: return "bag"
        case .toll: return "road.lanes"
        case .other: return "ellipsis.circle"
        }
    }
}

@Model
final class Expense {
    var date: Date
    var category: String
    var amount: Double
    var note: String

    init(date: Date = Date(), category: ExpenseCategory = .other, amount: Double = 0, note: String = "") {
        self.date = date
        self.category = category.rawValue
        self.amount = amount
        self.note = note
    }

    var categoryValue: ExpenseCategory { ExpenseCategory(rawValue: category) ?? .other }
}

// MARK: - Trips

@Model
final class Trip {
    var name: String
    var plannedDate: Date
    var stops: [String]
    var notes: String
    var createdAt: Date
    /// The route saved for riding without signal (`SavedRoute` as JSON), and when.
    /// Optional, so older installs migrate without changes.
    @Attribute(.externalStorage) var offlineRoute: Data?
    var offlineSavedAt: Date?
    /// Friendly names for `stops` (which may be exact "lat, lng" positions,
    /// e.g. a trip saved from the planner). Optional for older installs.
    var stopNames: [String]?

    init(name: String = "New trip", plannedDate: Date = Date(), stops: [String] = [], notes: String = "") {
        self.name = name
        self.plannedDate = plannedDate
        self.stops = stops
        self.notes = notes
        self.createdAt = Date()
        self.offlineRoute = nil
        self.offlineSavedAt = nil
        self.stopNames = nil
    }

    /// What to show for stop `i`: its saved name, else what Google gets.
    func stopName(_ i: Int) -> String {
        if let names = stopNames, i < names.count, !names[i].isEmpty { return names[i] }
        return i < stops.count ? stops[i] : ""
    }

    var stopNameList: [String] { stops.indices.map { stopName($0) } }
}

// MARK: - Document wallet

enum DocumentKind: String, CaseIterable, Identifiable {
    case license = "Driving licence"
    case bluebook = "Bluebook"
    case insurance = "Insurance"
    case pollution = "Pollution certificate"
    case permit = "Permit"
    case other = "Other"
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .license: return "person.text.rectangle"
        case .bluebook: return "book.closed"
        case .insurance: return "checkmark.shield"
        case .pollution: return "aqi.medium"
        case .permit: return "doc.badge.gearshape"
        case .other: return "doc.text"
        }
    }
}

@Model
final class DocumentItem {
    var uid: UUID
    var kind: String
    var title: String
    var number: String
    var expiryDate: Date?
    var remindDaysBefore: Int
    var notes: String
    @Attribute(.externalStorage) var frontImage: Data?
    @Attribute(.externalStorage) var backImage: Data?

    init(kind: DocumentKind = .license, title: String = "", number: String = "",
         expiryDate: Date? = nil, remindDaysBefore: Int = 15, notes: String = "") {
        self.uid = UUID()
        self.kind = kind.rawValue
        self.title = title
        self.number = number
        self.expiryDate = expiryDate
        self.remindDaysBefore = remindDaysBefore
        self.notes = notes
        self.frontImage = nil
        self.backImage = nil
    }

    var kindValue: DocumentKind { DocumentKind(rawValue: kind) ?? .other }
    var displayTitle: String { title.isEmpty ? kindValue.rawValue : title }

    var daysToExpiry: Int? {
        guard let expiryDate else { return nil }
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.startOfDay(for: expiryDate)
        return Calendar.current.dateComponents([.day], from: start, to: end).day
    }
}

// MARK: - Dash images & SOS contacts

@Model
final class DashImage {
    var createdAt: Date
    var caption: String
    @Attribute(.externalStorage) var imageData: Data?
    /// Zoom and position on the dash (`DashImageCrop`). Optional so older
    /// installs migrate without changes; nil = fill the frame, centred.
    var cropZoom: Double?
    var cropX: Double?
    var cropY: Double?
    /// Place in the rider's order; nil (older installs) = by date added.
    var sortOrder: Int?

    init(imageData: Data?, caption: String = "") {
        self.createdAt = Date()
        self.caption = caption
        self.imageData = imageData
        self.cropZoom = nil
        self.cropX = nil
        self.cropY = nil
        self.sortOrder = nil
    }

    var crop: DashImageCrop {
        get { DashImageCrop(zoom: cropZoom ?? 1, centerX: cropX ?? 0.5, centerY: cropY ?? 0.5) }
        set { cropZoom = newValue.zoom; cropX = newValue.centerX; cropY = newValue.centerY }
    }
}

@Model
final class EmergencyContact {
    var name: String
    var phone: String
    var createdAt: Date

    init(name: String = "", phone: String = "") {
        self.name = name
        self.phone = phone
        self.createdAt = Date()
    }
}

// MARK: - Saved places

/// A place the rider saved for quick navigation (Home, Office, a café…).
/// As many as wanted; shown as buttons above the Ride map.
@Model
final class SavedPlace {
    var name: String
    var address: String          // shown under the name; may be empty
    var latitude: Double
    var longitude: Double
    var sortOrder: Int
    var createdAt: Date

    init(name: String, address: String = "", latitude: Double, longitude: Double, sortOrder: Int = 0) {
        self.name = name
        self.address = address
        self.latitude = latitude
        self.longitude = longitude
        self.sortOrder = sortOrder
        self.createdAt = Date()
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Icon picked from the name, so Home and Office stand out.
    var symbol: String {
        let n = name.lowercased()
        if n.contains("home") || n.contains("house") || n.contains("ghar") { return "house.fill" }
        if n.contains("office") || n.contains("work") { return "briefcase.fill" }
        if n.contains("fuel") || n.contains("petrol") || n.contains("pump") { return "fuelpump.fill" }
        if n.contains("service") || n.contains("workshop") || n.contains("garage") { return "wrench.and.screwdriver.fill" }
        if n.contains("cafe") || n.contains("café") || n.contains("coffee") { return "cup.and.saucer.fill" }
        if n.contains("hotel") || n.contains("stay") || n.contains("lodge") { return "bed.double.fill" }
        return "star.fill"
    }
}

enum AppSchema {
    static let models: [any PersistentModel.Type] = [
        Bike.self, Ride.self, MaintenanceItem.self, ServiceRecord.self,
        FuelEntry.self, Expense.self, Trip.self, DocumentItem.self,
        DashImage.self, EmergencyContact.self, SavedPlace.self,
    ]
}
