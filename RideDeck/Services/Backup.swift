import Foundation
import SwiftData

/// One file with everything the rider entered: bike, rides (with tracks),
/// garage, fuel, spending, trips, documents (with photos), dash pictures,
/// SOS contacts, saved places, the header photo, every setting (also the
/// ones still at their standard value) and the Google usage counts.
///
/// Not included: the Google API key (a secret – re-enter it), dash logs and
/// downloaded map tiles.
///
/// Every list is optional, so older and newer backups can still be read.
struct BackupFile: Codable {
    var app: String = "Moto Deck"
    var format: Int = 1
    var createdAt: Date = Date()
    var appVersion: String = AppInfo.version

    var bikes: [BikeDTO]?
    var rides: [RideDTO]?
    var maintenance: [MaintenanceDTO]?
    var services: [ServiceDTO]?
    var fuel: [FuelDTO]?
    var expenses: [ExpenseDTO]?
    var trips: [TripDTO]?
    var documents: [DocumentDTO]?
    var dashImages: [DashImageDTO]?
    var contacts: [ContactDTO]?
    var savedPlaces: [PlaceDTO]?
    var headerImage: Data?
    /// Picture of the dash's Greeting screen.
    var greetingImage: Data?
    /// Selected UserDefaults values as a property list.
    var settings: Data?
    /// Google requests counted per month ("2026-12.routes": 52), and since when.
    var apiUsage: [String: Int]?
    var apiUsageSince: Date?

    /// `settings` unpacked.
    var settingValues: [String: Any] {
        guard let settings,
              let values = try? PropertyListSerialization.propertyList(from: settings, format: nil) as? [String: Any] else { return [:] }
        return values
    }

    var summary: String {
        var parts: [String] = []
        func add(_ count: Int?, _ one: String, _ many: String) {
            guard let count, count > 0 else { return }
            parts.append("\(count) \(count == 1 ? one : many)")
        }
        add(bikes?.count, "bike", "bikes")
        add(rides?.count, "ride", "rides")
        add(maintenance?.count, "maintenance item", "maintenance items")
        add(services?.count, "service", "services")
        add(fuel?.count, "fuel entry", "fuel entries")
        add(expenses?.count, "expense", "expenses")
        add(trips?.count, "trip", "trips")
        add(documents?.count, "document", "documents")
        add(savedPlaces?.count, "saved place", "saved places")
        add(contacts?.count, "SOS contact", "SOS contacts")
        add(dashImages?.count, "dash picture", "dash pictures")
        return parts.isEmpty ? "No data" : parts.joined(separator: ", ")
    }
}

// MARK: - Records

struct BikeDTO: Codable {
    var name: String, modelName: String, odometerKm: Double, tankLiters: Double
    var photo: Data?, createdAt: Date
    init(_ m: Bike) {
        name = m.name; modelName = m.modelName; odometerKm = m.odometerKm; tankLiters = m.tankLiters
        photo = m.photo; createdAt = m.createdAt
    }
    func make() -> Bike {
        let m = Bike(name: name, modelName: modelName, odometerKm: odometerKm, tankLiters: tankLiters)
        m.photo = photo; m.createdAt = createdAt
        return m
    }
}

struct RideDTO: Codable {
    var title: String, startDate: Date, endDate: Date, distanceMeters: Double, movingSeconds: Double
    var maxSpeedKmh: Double, elevationGainMeters: Double, notes: String, destination: String
    var trackData: Data?
    init(_ m: Ride) {
        title = m.title; startDate = m.startDate; endDate = m.endDate; distanceMeters = m.distanceMeters
        movingSeconds = m.movingSeconds; maxSpeedKmh = m.maxSpeedKmh; elevationGainMeters = m.elevationGainMeters
        notes = m.notes; destination = m.destination; trackData = m.trackData
    }
    func make() -> Ride {
        let m = Ride(title: title, startDate: startDate, endDate: endDate, distanceMeters: distanceMeters,
                     movingSeconds: movingSeconds, maxSpeedKmh: maxSpeedKmh,
                     elevationGainMeters: elevationGainMeters, destination: destination)
        m.notes = notes; m.trackData = trackData
        return m
    }
}

struct MaintenanceDTO: Codable {
    var uid: UUID, name: String, intervalKm: Double, intervalDays: Int, lastDoneKm: Double
    var lastDoneDate: Date, notes: String, kmReminderSent: Bool
    init(_ m: MaintenanceItem) {
        uid = m.uid; name = m.name; intervalKm = m.intervalKm; intervalDays = m.intervalDays
        lastDoneKm = m.lastDoneKm; lastDoneDate = m.lastDoneDate; notes = m.notes; kmReminderSent = m.kmReminderSent
    }
    func make() -> MaintenanceItem {
        let m = MaintenanceItem(name: name, intervalKm: intervalKm, intervalDays: intervalDays,
                                lastDoneKm: lastDoneKm, lastDoneDate: lastDoneDate, notes: notes)
        m.uid = uid; m.kmReminderSent = kmReminderSent
        return m
    }
}

struct ServiceDTO: Codable {
    var date: Date, odometerKm: Double, title: String, workshop: String, cost: Double, notes: String
    init(_ m: ServiceRecord) {
        date = m.date; odometerKm = m.odometerKm; title = m.title; workshop = m.workshop; cost = m.cost; notes = m.notes
    }
    func make() -> ServiceRecord {
        ServiceRecord(date: date, odometerKm: odometerKm, title: title, workshop: workshop, cost: cost, notes: notes)
    }
}

struct FuelDTO: Codable {
    var date: Date, odometerKm: Double, liters: Double, pricePerLiter: Double, isFullTank: Bool, station: String
    init(_ m: FuelEntry) {
        date = m.date; odometerKm = m.odometerKm; liters = m.liters; pricePerLiter = m.pricePerLiter
        isFullTank = m.isFullTank; station = m.station
    }
    func make() -> FuelEntry {
        FuelEntry(date: date, odometerKm: odometerKm, liters: liters, pricePerLiter: pricePerLiter,
                  isFullTank: isFullTank, station: station)
    }
}

struct ExpenseDTO: Codable {
    var date: Date, category: String, amount: Double, note: String
    init(_ m: Expense) { date = m.date; category = m.category; amount = m.amount; note = m.note }
    func make() -> Expense {
        let m = Expense(date: date, amount: amount, note: note)
        m.category = category
        return m
    }
}

struct TripDTO: Codable {
    var name: String, plannedDate: Date, stops: [String], notes: String, createdAt: Date
    var offlineRoute: Data?, offlineSavedAt: Date?
    var stopNames: [String]?
    init(_ m: Trip) {
        name = m.name; plannedDate = m.plannedDate; stops = m.stops; notes = m.notes; createdAt = m.createdAt
        offlineRoute = m.offlineRoute; offlineSavedAt = m.offlineSavedAt; stopNames = m.stopNames
    }
    func make() -> Trip {
        let m = Trip(name: name, plannedDate: plannedDate, stops: stops, notes: notes)
        m.createdAt = createdAt; m.offlineRoute = offlineRoute; m.offlineSavedAt = offlineSavedAt
        m.stopNames = stopNames
        return m
    }
}

struct DocumentDTO: Codable {
    var uid: UUID, kind: String, title: String, number: String, expiryDate: Date?
    var remindDaysBefore: Int, notes: String, frontImage: Data?, backImage: Data?
    init(_ m: DocumentItem) {
        uid = m.uid; kind = m.kind; title = m.title; number = m.number; expiryDate = m.expiryDate
        remindDaysBefore = m.remindDaysBefore; notes = m.notes; frontImage = m.frontImage; backImage = m.backImage
    }
    func make() -> DocumentItem {
        let m = DocumentItem(title: title, number: number, expiryDate: expiryDate,
                             remindDaysBefore: remindDaysBefore, notes: notes)
        m.uid = uid; m.kind = kind; m.frontImage = frontImage; m.backImage = backImage
        return m
    }
}

struct DashImageDTO: Codable {
    var createdAt: Date, caption: String, imageData: Data?
    var cropZoom: Double?, cropX: Double?, cropY: Double?, sortOrder: Int?
    init(_ m: DashImage) {
        createdAt = m.createdAt; caption = m.caption; imageData = m.imageData
        cropZoom = m.cropZoom; cropX = m.cropX; cropY = m.cropY; sortOrder = m.sortOrder
    }
    func make() -> DashImage {
        let m = DashImage(imageData: imageData, caption: caption)
        m.createdAt = createdAt
        m.cropZoom = cropZoom; m.cropX = cropX; m.cropY = cropY; m.sortOrder = sortOrder
        return m
    }
}

struct ContactDTO: Codable {
    var name: String, phone: String, createdAt: Date
    init(_ m: EmergencyContact) { name = m.name; phone = m.phone; createdAt = m.createdAt }
    func make() -> EmergencyContact {
        let m = EmergencyContact(name: name, phone: phone)
        m.createdAt = createdAt
        return m
    }
}

struct PlaceDTO: Codable {
    var name: String, address: String, latitude: Double, longitude: Double, sortOrder: Int, createdAt: Date
    init(_ m: SavedPlace) {
        name = m.name; address = m.address; latitude = m.latitude; longitude = m.longitude
        sortOrder = m.sortOrder; createdAt = m.createdAt
    }
    func make() -> SavedPlace {
        let m = SavedPlace(name: name, address: address, latitude: latitude, longitude: longitude, sortOrder: sortOrder)
        m.createdAt = createdAt
        return m
    }
}

// MARK: - Backup / restore

enum BackupError: LocalizedError {
    case notABackup
    case newerFormat

    var errorDescription: String? {
        switch self {
        case .notABackup: return "This file isn't a Moto Deck backup."
        case .newerFormat: return "This backup was made by a newer version of Moto Deck. Update the app first."
        }
    }
}

enum Backup {
    /// Settings carried in a backup (see `BackupPart.settingKeys`; add new
    /// ones there and in `SettingDefaults`). Not the Google key (Keychain, secret).
    static let settingKeys: [String] = BackupPart.allCases.flatMap(\.settingKeys)

    /// Builds the backup and writes it to a temporary file for sharing.
    @MainActor
    static func export(context: ModelContext) throws -> URL {
        let data = try encode(context: context)
        let stamp = Date().formatted(.iso8601.year().month().day())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Moto Deck backup \(stamp).json")
        try data.write(to: url, options: .atomic)
        UserDefaults.standard.set(Date().timeIntervalSinceReferenceDate, forKey: SettingsKey.lastBackup)
        AutoBackup.scheduleReminder()
        return url
    }

    /// The whole backup as JSON (also used by the automatic backups).
    @MainActor
    static func encode(context: ModelContext) throws -> Data {
        var file = BackupFile()
        file.bikes = all(Bike.self, context).map(BikeDTO.init)
        file.rides = all(Ride.self, context).map(RideDTO.init)
        file.maintenance = all(MaintenanceItem.self, context).map(MaintenanceDTO.init)
        file.services = all(ServiceRecord.self, context).map(ServiceDTO.init)
        file.fuel = all(FuelEntry.self, context).map(FuelDTO.init)
        file.expenses = all(Expense.self, context).map(ExpenseDTO.init)
        file.trips = all(Trip.self, context).map(TripDTO.init)
        file.documents = all(DocumentItem.self, context).map(DocumentDTO.init)
        file.dashImages = all(DashImage.self, context).map(DashImageDTO.init)
        file.contacts = all(EmergencyContact.self, context).map(ContactDTO.init)
        file.savedPlaces = all(SavedPlace.self, context).map(PlaceDTO.init)
        file.headerImage = try? Data(contentsOf: FileStore.url("header.jpg"))
        file.greetingImage = try? Data(contentsOf: FileStore.url(DashGreeting.imageFile))
        file.settings = settingsData()
        file.apiUsage = ApiUsage.allCounts
        file.apiUsageSince = ApiUsage.countingSince

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(file)
    }

    /// Reads a backup file picked in the Files app.
    static func read(_ url: URL) throws -> BackupFile {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(BackupFile.self, from: data), file.app == "Moto Deck" else {
            throw BackupError.notABackup
        }
        guard file.format <= 1 else { throw BackupError.newerFormat }
        return file
    }

    /// Replaces the chosen parts with the backup; the rest isn't touched.
    /// Saves a safety copy first and stops if that fails.
    @MainActor
    static func restore(_ file: BackupFile, parts: Set<BackupPart>, context: ModelContext) throws {
        let parts = parts.filter { $0.isIncluded(in: file) }
        try AutoBackup.writeSafetyCopy(context: context)

        // Reminders belong to the items, so they go and come with them.
        var newItems: [MaintenanceItem] = []
        var newDocs: [DocumentItem] = []
        let oldItems = parts.contains(.garage) ? all(MaintenanceItem.self, context) : []
        let oldDocs = parts.contains(.documents) ? all(DocumentItem.self, context) : []
        let oldReminders = oldItems.map(NotificationService.maintenanceID) + oldDocs.flatMap(NotificationService.documentIDs)

        if parts.contains(.garage) {
            newItems = (file.maintenance ?? []).map { $0.make() }
            replace(Bike.self, with: (file.bikes ?? []).map { $0.make() }, context)
            replace(MaintenanceItem.self, with: newItems, context)
            replace(ServiceRecord.self, with: (file.services ?? []).map { $0.make() }, context)
        }
        if parts.contains(.rides) {
            replace(Ride.self, with: (file.rides ?? []).map { $0.make() }, context)
        }
        if parts.contains(.spending) {
            replace(FuelEntry.self, with: (file.fuel ?? []).map { $0.make() }, context)
            replace(Expense.self, with: (file.expenses ?? []).map { $0.make() }, context)
        }
        if parts.contains(.trips) {
            replace(Trip.self, with: (file.trips ?? []).map { $0.make() }, context)
        }
        if parts.contains(.places) {
            replace(SavedPlace.self, with: (file.savedPlaces ?? []).map { $0.make() }, context)
        }
        if parts.contains(.documents) {
            newDocs = (file.documents ?? []).map { $0.make() }
            replace(DocumentItem.self, with: newDocs, context)
        }
        if parts.contains(.images) {
            replace(DashImage.self, with: (file.dashImages ?? []).map { $0.make() }, context)
        }
        if parts.contains(.sos) {
            replace(EmergencyContact.self, with: (file.contacts ?? []).map { $0.make() }, context)
        }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }

        NotificationService.cancel(ids: oldReminders)
        for item in newItems { NotificationService.scheduleMaintenance(item) }
        for doc in newDocs { NotificationService.scheduleDocument(doc) }

        if parts.contains(.appSettings) {
            FileStore.save(file.headerImage, as: "header.jpg")
            let headerVersion = UserDefaults.standard.integer(forKey: "headerVersion")
            UserDefaults.standard.set(headerVersion + 1, forKey: "headerVersion")
        }
        applySettings(file.settingValues, keys: parts.flatMap(\.settingKeys))
        if parts.contains(.dashSettings) {
            // Backups from before the Greeting screen leave its picture alone.
            if file.settingValues[SettingsKey.dashGreetingCrop] != nil {
                FileStore.save(file.greetingImage, as: DashGreeting.imageFile)
            }
            NotificationCenter.default.post(name: .dashSettingsRestored, object: nil)
        }
        if parts.contains(.usage) { ApiUsage.merge(file.apiUsage ?? [:], since: file.apiUsageSince) }
        AutoBackup.scheduleReminder()
    }

    // MARK: Helpers

    private static func all<T: PersistentModel>(_ type: T.Type, _ context: ModelContext) -> [T] {
        (try? context.fetch(FetchDescriptor<T>())) ?? []
    }

    private static func replace<T: PersistentModel>(_ type: T.Type, with new: [T], _ context: ModelContext) {
        for object in all(type, context) { context.delete(object) }
        for object in new { context.insert(object) }
    }

    /// Every setting with the value in use, changed by the rider or not.
    private static func settingsData() -> Data? {
        let defaults = SettingDefaults.values
        var values: [String: Any] = [:]
        for key in settingKeys {
            if let value = UserDefaults.standard.object(forKey: key) ?? defaults[key] { values[key] = value }
        }
        return try? PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
    }

    /// Settings an older backup doesn't know keep their current value.
    private static func applySettings(_ values: [String: Any], keys: [String]) {
        for key in keys {
            guard let value = values[key] else { continue }
            // Terms accepted since the backup stay accepted.
            if key == "acceptedTermsVersion", let version = value as? Int,
               version < UserDefaults.standard.integer(forKey: key) { continue }
            UserDefaults.standard.set(value, forKey: key)
        }
    }
}
