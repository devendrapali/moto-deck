import Foundation
import SwiftData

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

    static func defaults(odometer: Double) -> [MaintenanceItem] {
        // Starting points only – check the owner's manual for your bike
        // and edit these in the app.
        [
            MaintenanceItem(name: "Periodic service", intervalKm: 10_000, intervalDays: 365, lastDoneKm: odometer),
            MaintenanceItem(name: "Engine oil & filter", intervalKm: 10_000, intervalDays: 365, lastDoneKm: odometer),
            MaintenanceItem(name: "Chain clean & lube", intervalKm: 500, intervalDays: 0, lastDoneKm: odometer),
            MaintenanceItem(name: "Chain slack check", intervalKm: 1_000, intervalDays: 0, lastDoneKm: odometer),
            MaintenanceItem(name: "Tyre pressure check", intervalKm: 0, intervalDays: 14, lastDoneKm: odometer),
            MaintenanceItem(name: "Air filter clean", intervalKm: 5_000, intervalDays: 0, lastDoneKm: odometer),
            MaintenanceItem(name: "Brake fluid", intervalKm: 0, intervalDays: 730, lastDoneKm: odometer),
            MaintenanceItem(name: "Coolant", intervalKm: 0, intervalDays: 730, lastDoneKm: odometer),
        ]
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

    init(name: String = "New trip", plannedDate: Date = Date(), stops: [String] = [], notes: String = "") {
        self.name = name
        self.plannedDate = plannedDate
        self.stops = stops
        self.notes = notes
        self.createdAt = Date()
    }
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

    init(imageData: Data?, caption: String = "") {
        self.createdAt = Date()
        self.caption = caption
        self.imageData = imageData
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

enum AppSchema {
    static let models: [any PersistentModel.Type] = [
        Bike.self, Ride.self, MaintenanceItem.self, ServiceRecord.self,
        FuelEntry.self, Expense.self, Trip.self, DocumentItem.self,
        DashImage.self, EmergencyContact.self,
    ]
}
