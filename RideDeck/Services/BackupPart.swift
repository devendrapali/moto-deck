import Foundation

/// The parts of a backup the rider can restore one by one. Restoring a part
/// replaces that part on the phone and leaves the others alone.
enum BackupPart: String, CaseIterable, Identifiable {
    case garage, rides, spending, trips, places, documents, images, sos, appSettings, dashSettings, usage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .garage: return "Bike & garage"
        case .rides: return "Rides"
        case .spending: return "Fuel & spending"
        case .trips: return "Trips"
        case .places: return "Saved places"
        case .documents: return "Document wallet"
        case .images: return "My images"
        case .sos: return "Emergency SOS"
        case .appSettings: return "App settings & Home screen"
        case .dashSettings: return "Dash settings"
        case .usage: return "Google usage counts"
        }
    }

    var symbol: String {
        switch self {
        case .garage: return "wrench.and.screwdriver"
        case .rides: return "road.lanes"
        case .spending: return "fuelpump"
        case .trips: return "map"
        case .places: return "star"
        case .documents: return "wallet.pass"
        case .images: return "photo.on.rectangle"
        case .sos: return "sos"
        case .appSettings: return "gearshape"
        case .dashSettings: return "dot.radiowaves.left.and.right"
        case .usage: return "chart.bar"
        }
    }

    /// Settings restored with this part.
    var settingKeys: [String] {
        switch self {
        case .garage: return ["maintenanceSuggestionsVersion"]
        case .sos: return [SettingsKey.emergencyNumbers]
        case .appSettings:
            return [SettingsKey.currency, SettingsKey.riderName, SettingsKey.hasDash, SettingsKey.travelMode,
                    SettingsKey.voiceGuidance, SettingsKey.autoOdometer, SettingsKey.walletLock,
                    SettingsKey.dashTiles, SettingsKey.autoBackup, SettingsKey.backupReminder,
                    "plannerMapStyle", "plannerTraffic", "acceptedTermsVersion"]
        case .dashSettings:
            return [SettingsKey.dashSSID, SettingsKey.dashIP, SettingsKey.dashMode,
                    SettingsKey.dashFPS, SettingsKey.dashHostname, SettingsKey.dashReplyCommands,
                    SettingsKey.dashSafeInset,
                    SettingsKey.dashEncoder, SettingsKey.dashVideoKbps,
                    SettingsKey.dashMapTiles, SettingsKey.dashMapTheme, SettingsKey.dashTraffic, SettingsKey.mapKeepDays,
                    SettingsKey.leftHandTraffic,
                    SettingsKey.dashLostAlert, SettingsKey.lowRangeKm,
                    SettingsKey.dashStatsBig, SettingsKey.dashStatsSmall, SettingsKey.dashCaptionPlace,
                    SettingsKey.dashScreen, SettingsKey.dashScreensOff, SettingsKey.dashNearestFuel,
                    SettingsKey.dashGreetingOnConnect, SettingsKey.dashGreetingCustom, SettingsKey.dashGreetingText,
                    SettingsKey.dashGreetingName, SettingsKey.dashGreetingColor, SettingsKey.dashGreetingOpacity,
                    SettingsKey.dashGreetingOutline, SettingsKey.dashGreetingCrop]
        default: return []
        }
    }

    /// The backup knows this part, even if it was empty when it was made
    /// (restoring it then clears the part).
    func isIncluded(in file: BackupFile) -> Bool {
        if contents(of: file) != nil { return true }
        switch self {
        case .rides: return file.rides != nil
        case .spending: return file.fuel != nil && file.expenses != nil
        case .trips: return file.trips != nil
        case .places: return file.savedPlaces != nil
        case .documents: return file.documents != nil
        case .images: return file.dashImages != nil
        case .garage, .sos, .appSettings, .dashSettings, .usage: return false
        }
    }

    /// What the backup holds for this part ("6 rides"); nil when it has nothing.
    func contents(of file: BackupFile) -> String? {
        switch self {
        case .garage:
            guard let bikes = file.bikes, !bikes.isEmpty else { return nil }
            return Self.list([(bikes.count, "bike", "bikes"),
                              (file.maintenance?.count ?? 0, "maintenance item", "maintenance items"),
                              (file.services?.count ?? 0, "service", "services")])
        case .rides: return Self.list([(file.rides?.count ?? 0, "ride", "rides")])
        case .spending:
            return Self.list([(file.fuel?.count ?? 0, "fuel entry", "fuel entries"),
                              (file.expenses?.count ?? 0, "expense", "expenses")])
        case .trips: return Self.list([(file.trips?.count ?? 0, "trip", "trips")])
        case .places: return Self.list([(file.savedPlaces?.count ?? 0, "saved place", "saved places")])
        case .documents: return Self.list([(file.documents?.count ?? 0, "document", "documents")])
        case .images: return Self.list([(file.dashImages?.count ?? 0, "picture", "pictures")])
        case .sos:
            let contacts = Self.list([(file.contacts?.count ?? 0, "contact", "contacts")])
            let numbers = file.settingValues[SettingsKey.emergencyNumbers] != nil ? "emergency numbers" : nil
            let parts = [contacts, numbers].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: ", ")
        case .appSettings, .dashSettings:
            let values = file.settingValues
            let count = settingKeys.filter { values[$0] != nil }.count
            let photo = self == .appSettings ? (file.headerImage != nil ? ", header photo" : "")
                : (file.greetingImage != nil ? ", greeting picture" : "")
            return count == 0 ? nil : "\(count) settings" + photo
        case .usage:
            return (file.apiUsage ?? [:]).isEmpty ? nil : "Requests per month; the higher count is kept"
        }
    }

    private static func list(_ items: [(count: Int, one: String, many: String)]) -> String? {
        let parts = items.filter { $0.count > 0 }.map { "\($0.count) \($0.count == 1 ? $0.one : $0.many)" }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

/// Values used for settings the rider never changed, so a backup always
/// holds what the app is really using. Keep in step with AppSettings and the
/// `@AppStorage` defaults.
enum SettingDefaults {
    static var values: [String: Any] {
        [
            SettingsKey.currency: "Rs", SettingsKey.riderName: "", SettingsKey.hasDash: true,
            SettingsKey.travelMode: "TWO_WHEELER", SettingsKey.voiceGuidance: false,
            SettingsKey.autoOdometer: true, SettingsKey.walletLock: false,
            SettingsKey.dashTiles: DashboardTile.defaultList,
            SettingsKey.autoBackup: AutoBackup.Frequency.weekly.rawValue,
            SettingsKey.backupReminder: AutoBackup.Frequency.monthly.rawValue,
            "plannerMapStyle": PlannerMapStyle.standard.rawValue, "plannerTraffic": false,
            SettingsKey.emergencyNumbers: (try? JSONEncoder().encode(EmergencyNumber.nepalDefaults)) ?? Data(),

            SettingsKey.dashSSID: "", SettingsKey.dashIP: "192.168.1.1",
            SettingsKey.dashMode: "auto", SettingsKey.dashFPS: 4, SettingsKey.dashHostname: "iPhone",
            SettingsKey.dashReplyCommands: false, SettingsKey.dashSafeInset: AppSettings.defaultSafeInset,
            SettingsKey.dashEncoder: "software", SettingsKey.dashVideoKbps: 500,
            SettingsKey.dashMapTiles: true, SettingsKey.dashMapTheme: "auto", SettingsKey.dashTraffic: false,
            SettingsKey.mapKeepDays: 14,
            SettingsKey.leftHandTraffic: true, SettingsKey.dashLostAlert: true, SettingsKey.lowRangeKm: 40,
            SettingsKey.dashStatsBig: DashStat.defaultBig.rawValue,
            SettingsKey.dashStatsSmall: DashStat.defaultSmall.map(\.rawValue).joined(separator: ","),
            SettingsKey.dashCaptionPlace: CaptionPlace.bottomRight.rawValue,
            SettingsKey.dashScreen: DashScreen.routeSketch.rawValue,
            SettingsKey.dashScreensOff: "", SettingsKey.dashNearestFuel: true,
            SettingsKey.dashGreetingOnConnect: true, SettingsKey.dashGreetingCustom: false,
            SettingsKey.dashGreetingText: "", SettingsKey.dashGreetingName: "",
            SettingsKey.dashGreetingColor: DashGreeting.defaultColor,
            SettingsKey.dashGreetingOpacity: DashGreeting.defaultOpacity,
            SettingsKey.dashGreetingOutline: true, SettingsKey.dashGreetingCrop: DashImageCrop.standard.text,
        ]
    }
}
