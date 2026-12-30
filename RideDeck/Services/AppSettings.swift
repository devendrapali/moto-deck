import Foundation
import Security

/// Keys used with @AppStorage in views and read directly by services.
enum SettingsKey {
    static let currency = "currency"
    static let riderName = "riderName"
    /// Off for riders without a Royal Enfield Tripper dash: hides the dash parts.
    static let hasDash = "hasTripperDash"
    static let emergencyNumbers = "emergencyNumbers"    // JSON [EmergencyNumber]
    static let lastBackup = "lastBackupDate"
    static let travelMode = "travelMode"
    static let voiceGuidance = "voiceGuidance"
    static let autoOdometer = "autoOdometer"
    static let walletLock = "walletLock"
    static let dashSSID = "dashSSID"
    static let dashIP = "dashIP"
    static let dashMode = "dashMode"            // "auto", "broadcast", "unicast"
    static let dashFPS = "dashFPS"
    /// v2 (2026-12-21): the grid photo showed the dash shows almost the whole
    /// picture, so the default dropped to 8 and earlier values (e.g. 40) reset.
    static let dashSafeInset = "dashSafeInsetV2"
    static let dashReplyCommands = "dashReplyCommands"
    static let dashHostname = "dashHostname"
    static let dashEncoder = "dashEncoder"          // "software" (works locked) or "hardware"
    static let dashVideoKbps = "dashVideoKbps"
    static let dashMapTiles = "dashMapTiles"
    static let dashMapTheme = "dashMapTheme"        // "auto" (sunrise/sunset), "dark", "light"
    static let dashTraffic = "dashTraffic"          // live traffic colours on the dash map
    static let leftHandTraffic = "dashLeftHandTraffic" // roundabout icons go clockwise
    static let dashLostAlert = "dashLostAlert"         // notify when the dash drops mid-ride
    static let lowRangeKm = "lowRangeAlertKm"          // warn below this fuel range (0 = off)
    /// Last fuel range heard from the dash, and when (state, not in backups).
    static let lastFuelRange = "lastFuelRangeKm"
    static let lastFuelRangeAt = "lastFuelRangeAt"
    static let dashScreen = "dashScreen"               // DashScreen raw value: the screen picked last
    static let dashScreensOff = "dashScreensOff"       // comma list of DashScreen raw values
    static let dashNearestFuel = "dashNearestFuel"     // nearest fuel station on the dash map when the range is low
    static let dashGreetingOnConnect = "dashGreetingOnConnect"
    static let dashGreetingCustom = "dashGreetingCustom"   // own words instead of "Good morning"
    static let dashGreetingText = "dashGreetingText"
    static let dashGreetingName = "dashGreetingName"       // empty = the bike's name
    static let dashGreetingColor = "dashGreetingColor"     // overlay, "#RRGGBB"
    static let dashGreetingOpacity = "dashGreetingOpacity" // overlay, 0…0.9
    static let dashGreetingOutline = "dashGreetingOutline"
    static let dashGreetingCrop = "dashGreetingCrop"       // DashImageCrop as "zoom,x,y"
    static let dashCaptionPlace = "dashCaptionPlace"   // CaptionPlace raw value (My images)
    static let dashStatsBig = "dashStatsBig"           // DashStat raw value
    static let dashStatsSmall = "dashStatsSmall"       // comma list of DashStat raw values
    static let autoBackup = "autoBackup"               // AutoBackup.Frequency raw value
    static let backupReminder = "backupReminder"       // AutoBackup.Frequency raw value
    static let lastAutoBackup = "lastAutoBackupDate"   // state, not in backups
    static let mapKeepDays = "mapKeepDays"             // 7, 14 or 30: downloaded map tiles are deleted after this
    static let dashTiles = "dashboardTiles"
    static let googleKeyName = "googleMapsApiKey"
}

enum AppSettings {
    private static var d: UserDefaults { .standard }

    static var currency: String { d.string(forKey: SettingsKey.currency) ?? "Rs" }
    static var travelMode: String { d.string(forKey: SettingsKey.travelMode) ?? "TWO_WHEELER" }
    static var voiceGuidance: Bool { d.object(forKey: SettingsKey.voiceGuidance) as? Bool ?? false }   // off unless turned on
    static var autoOdometer: Bool { d.object(forKey: SettingsKey.autoOdometer) as? Bool ?? true }
    static var hasDash: Bool { d.object(forKey: SettingsKey.hasDash) as? Bool ?? true }

    static var dashSSID: String { d.string(forKey: SettingsKey.dashSSID) ?? "" }
    static var dashIP: String {
        let v = d.string(forKey: SettingsKey.dashIP) ?? ""
        return v.isEmpty ? "192.168.1.1" : v
    }
    static var dashMode: String { d.string(forKey: SettingsKey.dashMode) ?? "auto" }
    static var dashFPS: Int {
        let v = d.integer(forKey: SettingsKey.dashFPS)
        return v == 0 ? 4 : min(max(v, 2), 12)
    }
    static let defaultSafeInset = 8.0
    static var dashSafeInset: Double { d.object(forKey: SettingsKey.dashSafeInset) as? Double ?? defaultSafeInset }
    static var dashReplyCommands: Bool { d.bool(forKey: SettingsKey.dashReplyCommands) }
    static var dashEncoder: String { d.string(forKey: SettingsKey.dashEncoder) ?? "software" }
    static var dashVideoKbps: Int {
        let v = d.integer(forKey: SettingsKey.dashVideoKbps)
        return v == 0 ? 500 : min(max(v, 150), 2000)
    }
    /// Download Google map tiles along the route for the dash map.
    static var dashMapTiles: Bool { d.object(forKey: SettingsKey.dashMapTiles) as? Bool ?? true }
    static var dashMapTheme: String { d.string(forKey: SettingsKey.dashMapTheme) ?? "auto" }
    /// Live traffic colours on the dash map (off unless the rider wants them:
    /// they use mobile data and map tiles from Google's free allowance).
    static var dashTraffic: Bool { dashMapTiles && d.bool(forKey: SettingsKey.dashTraffic) }
    /// The dash screen the rider picked last; Map until they pick one.
    static var dashScreen: DashScreen {
        get {
            let saved = (d.object(forKey: SettingsKey.dashScreen) as? Int).flatMap(DashScreen.init(rawValue:)) ?? .routeSketch
            return dashScreensOn.contains(saved) ? saved : fallbackScreen
        }
        set { d.set(newValue.rawValue, forKey: SettingsKey.dashScreen) }
    }
    /// The screens in the pickers and on the joystick, in order. Never empty.
    static var dashScreensOn: [DashScreen] {
        get {
            let off = (d.string(forKey: SettingsKey.dashScreensOff) ?? "").split(separator: ",").compactMap { Int($0) }
            let on = DashScreen.allCases.filter { !off.contains($0.rawValue) }
            return on.isEmpty ? DashScreen.allCases : on
        }
        set {
            let off = DashScreen.allCases.filter { !newValue.contains($0) }.map { String($0.rawValue) }
            d.set(off.joined(separator: ","), forKey: SettingsKey.dashScreensOff)
        }
    }
    /// Used when the picked screen is switched off: Map, else the first one.
    static var fallbackScreen: DashScreen {
        let on = dashScreensOn
        return on.contains(.routeSketch) ? .routeSketch : on[0]
    }
    static var dashNearestFuel: Bool { d.object(forKey: SettingsKey.dashNearestFuel) as? Bool ?? true }

    // Greeting screen
    static var dashGreetingOnConnect: Bool { d.object(forKey: SettingsKey.dashGreetingOnConnect) as? Bool ?? true }
    static var dashGreetingCustom: Bool { d.bool(forKey: SettingsKey.dashGreetingCustom) }
    static var dashGreetingText: String { d.string(forKey: SettingsKey.dashGreetingText) ?? "" }
    static var dashGreetingName: String { d.string(forKey: SettingsKey.dashGreetingName) ?? "" }
    static var dashGreetingColor: String { d.string(forKey: SettingsKey.dashGreetingColor) ?? DashGreeting.defaultColor }
    static var dashGreetingOpacity: Double {
        let v = d.object(forKey: SettingsKey.dashGreetingOpacity) as? Double ?? DashGreeting.defaultOpacity
        return min(DashGreeting.maxOpacity, max(0, v))
    }
    static var dashGreetingOutline: Bool { d.object(forKey: SettingsKey.dashGreetingOutline) as? Bool ?? true }
    static var dashGreetingCrop: DashImageCrop { DashImageCrop(text: d.string(forKey: SettingsKey.dashGreetingCrop) ?? "") }

    /// Where captions go on the "My images" screen.
    static var dashCaptionPlace: CaptionPlace {
        CaptionPlace(rawValue: d.string(forKey: SettingsKey.dashCaptionPlace) ?? "") ?? .bottomRight
    }
    /// Drive on the left (Nepal, India, UK…): clockwise roundabout icons.
    static var leftHandTraffic: Bool { d.object(forKey: SettingsKey.leftHandTraffic) as? Bool ?? true }
    /// Lock-screen alert when the dash stays lost for 30 s while navigating and moving.
    static var dashLostAlert: Bool { d.object(forKey: SettingsKey.dashLostAlert) as? Bool ?? true }
    /// Notify when the dash's fuel range drops below this (km); 0 = off.
    static var lowRangeKm: Int { d.object(forKey: SettingsKey.lowRangeKm) as? Int ?? 40 }
    /// Dash Wi-Fi password (every Tripper uses this one).
    static let dashPassword = "12345678"
    /// Off: the join needs the Hotspot Configuration entitlement, which a free
    /// Apple ID can't sign (code 8, 2026-12-22). The switch is hidden in Dash
    /// settings until a paid-account build brings it back.
    static var dashJoinWiFi: Bool { false }
    /// Days downloaded map tiles are kept (7, 14 or 30; default 14).
    static var mapKeepDays: Int {
        let v = d.integer(forKey: SettingsKey.mapKeepDays)
        return [7, 14, 30].contains(v) ? v : 14
    }
    static var dashHostname: String {
        let v = d.string(forKey: SettingsKey.dashHostname) ?? ""
        return v.isEmpty ? "iPhone" : v
    }

    static var googleApiKey: String {
        get { Keychain.get(SettingsKey.googleKeyName) ?? "" }
        set { Keychain.set(newValue, for: SettingsKey.googleKeyName) }
    }
}

enum Keychain {
    static func set(_ value: String, for key: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(base as CFDictionary)
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(trimmed.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - Formatting helpers

enum Fmt {
    static func money(_ value: Double) -> String {
        "\(AppSettings.currency) " + value.formatted(.number.precision(.fractionLength(0...2)))
    }

    static func km(_ km: Double, digits: Int = 1) -> String {
        km.formatted(.number.precision(.fractionLength(0...digits))) + " km"
    }

    /// "350 m" below 1 km, "2.4 km" above.
    static func distance(_ meters: Double) -> String {
        if meters < 1000 {
            let rounded = meters < 100 ? (meters / 10).rounded() * 10 : (meters / 50).rounded() * 50
            return "\(Int(max(0, rounded))) m"
        }
        return String(format: "%.1f km", meters / 1000)
    }

    static func duration(_ seconds: Double) -> String {
        let s = Int(max(0, seconds))
        let h = s / 3600, m = (s % 3600) / 60
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m \(s % 60)s"
    }

    static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}
