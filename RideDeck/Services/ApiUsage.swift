import Foundation

/// The Google APIs Moto Deck pays per request for, with Google's free
/// monthly allowance (per billing account, since the March 2025 pricing:
/// Essentials 10,000 / Pro 5,000 a month; 2D map tiles 100,000).
/// Check Google's pricing page if they change.
enum GoogleAPI: String, CaseIterable, Identifiable {
    case routes, places, geocoding, mapTiles

    var id: String { rawValue }

    var title: String {
        switch self {
        case .routes: return "Routes API"
        case .places: return "Places API (New)"
        case .geocoding: return "Geocoding API"
        case .mapTiles: return "Map Tiles API"
        }
    }

    /// Google's price list name for what the app asks for.
    var sku: String {
        switch self {
        case .routes: return "Compute Routes Essentials"
        case .places: return "Text Search Pro"
        case .geocoding: return "Geocoding"
        case .mapTiles: return "2D Map Tiles"
        }
    }

    var usedFor: String {
        switch self {
        case .routes: return "route previews, navigation, reroutes"
        case .places: return "searching places, and the nearest fuel station on the dash when the range is low"
        case .geocoding: return "street names for dropped pins"
        case .mapTiles: return "the map on the dash, and its traffic colours (each tile downloaded)"
        }
    }

    var freePerMonth: Int {
        switch self {
        case .routes: return 10_000
        case .places: return 5_000
        case .geocoding: return 10_000
        case .mapTiles: return 100_000
        }
    }
}

/// Counts the paid Google requests this phone makes, per month. Google's
/// free allowance resets on the 1st, Pacific time, so months are counted in
/// Pacific time too. Only requests Google answered count (as Google bills).
/// Google Cloud Console stays the official figure: this can't see other
/// devices using the same key, or requests made before this was added.
enum ApiUsage {
    private static let storeKey = "googleApiUsage"      // ["2026-12.routes": 12, …]
    private static let sinceKey = "googleApiUsageSince"
    private static let lock = NSLock()

    static func record(_ api: GoogleAPI, count: Int = 1) {
        let key = "\(monthKey(for: Date())).\(api.rawValue)"
        lock.lock()
        let d = UserDefaults.standard
        var all = d.dictionary(forKey: storeKey) as? [String: Int] ?? [:]
        all[key, default: 0] += count
        // Keep about two years.
        if all.count > 200 {
            let cutoff = monthKey(for: Date().addingTimeInterval(-730 * 86_400))
            all = all.filter { $0.key >= cutoff }
        }
        d.set(all, forKey: storeKey)
        if d.object(forKey: sinceKey) == nil { d.set(Date(), forKey: sinceKey) }
        lock.unlock()
    }

    static func count(_ api: GoogleAPI, month: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        let all = UserDefaults.standard.dictionary(forKey: storeKey) as? [String: Int] ?? [:]
        return all["\(month).\(api.rawValue)"] ?? 0
    }

    /// All counts, for the backup.
    static var allCounts: [String: Int] {
        lock.lock(); defer { lock.unlock() }
        return UserDefaults.standard.dictionary(forKey: storeKey) as? [String: Int] ?? [:]
    }

    /// Counts from a backup. The higher count wins: on the same phone the
    /// backup's requests are already counted, so adding would count twice.
    static func merge(_ counts: [String: Int], since: Date?) {
        lock.lock(); defer { lock.unlock() }
        let d = UserDefaults.standard
        let current = d.dictionary(forKey: storeKey) as? [String: Int] ?? [:]
        d.set(current.merging(counts, uniquingKeysWith: max), forKey: storeKey)
        if let since, since < (d.object(forKey: sinceKey) as? Date ?? .distantFuture) { d.set(since, forKey: sinceKey) }
    }

    /// When counting started on this phone.
    static var countingSince: Date? { UserDefaults.standard.object(forKey: sinceKey) as? Date }

    static func reset() {
        lock.lock()
        UserDefaults.standard.removeObject(forKey: storeKey)
        UserDefaults.standard.set(Date(), forKey: sinceKey)
        lock.unlock()
    }

    private static let pacific: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        return c
    }()

    /// "2026-12" in Pacific time (when Google's free allowance resets).
    static func monthKey(for date: Date) -> String {
        let parts = pacific.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    static var thisMonth: String { monthKey(for: Date()) }

    static var lastMonth: String {
        let start = pacific.date(from: pacific.dateComponents([.year, .month], from: Date())) ?? Date()
        return monthKey(for: start.addingTimeInterval(-86_400))
    }

    /// Human month name for a key, e.g. "December 2026".
    static func monthTitle(_ key: String) -> String {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, let date = pacific.date(from: DateComponents(year: parts[0], month: parts[1], day: 15)) else {
            return key
        }
        let f = DateFormatter()
        f.dateFormat = "LLLL yyyy"
        return f.string(from: date)
    }

    /// When this month's allowance starts again, in local time.
    static var nextReset: Date {
        let start = pacific.date(from: pacific.dateComponents([.year, .month], from: Date())) ?? Date()
        return pacific.date(byAdding: .month, value: 1, to: start) ?? Date()
    }
}
