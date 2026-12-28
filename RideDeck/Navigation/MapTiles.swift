import UIKit
import CoreLocation

/// The two looks of the dash map. The dash itself switches between a dark
/// and a light look (auto by light); see `DashMapTheme` for how we pick.
enum MapTheme: String, CaseIterable {
    case dark, light

    /// Cache folder / session name. Bump the number when a style changes.
    var styleVersion: String { self == .dark ? "dark-v1" : "light-v1" }
}

/// Google Map Tiles API (2D roadmap tiles, dark or light style) for the dash map.
///
/// Tiles along the route are downloaded when navigation starts and kept in
/// the Caches folder, so the dash map is drawn from local files and keeps
/// working with the phone locked or with weak signal. Missing tiles are
/// fetched on demand. Needs "Map Tiles API" enabled for the Google key.
final class MapTileStore {
    static let shared = MapTileStore()

    struct Key: Hashable {
        var z: Int
        var x: Int
        var y: Int
        var theme: MapTheme = .dark
    }

    /// Shown on the dash next to the Google wordmark (required attribution).
    var attribution: String {
        lock.lock(); defer { lock.unlock() }
        return _attribution
    }
    var lastError: String? {
        lock.lock(); defer { lock.unlock() }
        return _lastError
    }
    private var _attribution = "Map data ©Google"
    private var _lastError: String?
    private func setError(_ text: String?) {
        lock.lock()
        _lastError = text
        lock.unlock()
    }

    private let lock = NSLock()
    private var memory: [Key: UIImage] = [:]
    private var memoryOrder: [Key] = []
    private let memoryLimit = 120
    private var inFlight = Set<Key>()
    private var failed: [Key: Date] = [:]
    private let urlSession: URLSession
    /// Separate connections for tiles the dash needs right now, so they
    /// don't wait behind the route prefetch.
    private let urgentSession: URLSession
    private let cacheRoot: URL

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.httpMaximumConnectionsPerHost = 6
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        urlSession = URLSession(configuration: config)
        let urgent = URLSessionConfiguration.default
        urgent.timeoutIntervalForRequest = 10
        urgent.httpMaximumConnectionsPerHost = 4
        urgent.requestCachePolicy = .reloadIgnoringLocalCacheData
        urgentSession = URLSession(configuration: urgent)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        cacheRoot = caches.appendingPathComponent("MapTiles", isDirectory: true)
        for theme in MapTheme.allCases {
            try? FileManager.default.createDirectory(at: cacheDir(theme), withIntermediateDirectories: true)
        }
        DispatchQueue.global(qos: .utility).async { self.purgeOldTiles() }
    }

    private func cacheDir(_ theme: MapTheme) -> URL {
        cacheRoot.appendingPathComponent(theme.styleVersion, isDirectory: true)
    }

    // MARK: Tile access (any thread)

    /// Returns the tile if it's in memory or on disk; otherwise starts a
    /// download (when allowed) and returns nil for now.
    func tile(_ key: Key, download: Bool = true) -> UIImage? {
        lock.lock()
        if let image = memory[key] {
            lock.unlock()
            return image
        }
        lock.unlock()

        let url = fileURL(key)
        if let image = UIImage(contentsOfFile: url.path)?.preparingForDisplay() {
            remember(key, image)
            return image
        }
        if download && AppSettings.dashMapTiles { fetchLater(key) }
        return nil
    }

    private func remember(_ key: Key, _ image: UIImage) {
        lock.lock()
        defer { lock.unlock() }
        if memory[key] == nil { memoryOrder.append(key) }
        memory[key] = image
        while memoryOrder.count > memoryLimit {
            memory[memoryOrder.removeFirst()] = nil
        }
    }

    private func fileURL(_ key: Key) -> URL {
        cacheDir(key.theme).appendingPathComponent("\(key.z)_\(key.x)_\(key.y).png")
    }

    private func fetchLater(_ key: Key) {
        lock.lock()
        if inFlight.contains(key) || inFlight.count > 24 {
            lock.unlock()
            return
        }
        if let when = failed[key], Date().timeIntervalSince(when) < 60 {
            lock.unlock()
            return
        }
        inFlight.insert(key)
        lock.unlock()
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            let ok = await self.download(key, urgent: true)
            self.finishFetch(key, ok: ok)
        }
    }

    private func finishFetch(_ key: Key, ok: Bool) {
        lock.lock()
        inFlight.remove(key)
        if !ok { failed[key] = Date() }
        lock.unlock()
    }

    private func setAttribution(_ text: String) {
        lock.lock()
        _attribution = text
        lock.unlock()
    }

    // MARK: Prefetch along a route

    /// Downloads the tiles covering a corridor along the route.
    /// Returns (tiles needed, tiles downloaded now, failures).
    @discardableResult
    func prefetch(route: [CLLocationCoordinate2D], themes: [MapTheme] = [.dark], zooms: [Int] = [15, 16],
                  radius: Int = 1, limit: Int = 3000,
                  progress: (@Sendable (Int, Int) -> Void)? = nil) async -> (needed: Int, downloaded: Int, failed: Int) {
        guard AppSettings.dashMapTiles, route.count > 1, !AppSettings.googleApiKey.isEmpty else { return (0, 0, 0) }
        let wanted = Self.routeKeys(route, themes: themes, zooms: zooms, radius: radius, limit: limit)
        let missing = wanted.filter { !FileManager.default.fileExists(atPath: fileURL($0).path) }
        await updateAttribution(route: route, theme: themes.first ?? .dark)
        guard !missing.isEmpty else { return (wanted.count, 0, 0) }

        var downloaded = 0
        var failures = 0
        var index = 0
        while index < missing.count {
            let batch = missing[index..<min(index + 8, missing.count)]
            index += batch.count
            let result = await withTaskGroup(of: Bool.self, returning: (Int, Int).self) { group in
                for key in batch { group.addTask { await self.download(key) } }
                var good = 0, bad = 0
                for await ok in group { if ok { good += 1 } else { bad += 1 } }
                return (good, bad)
            }
            downloaded += result.0
            failures += result.1
            progress?(index, missing.count)
            if failures > 20 && downloaded == 0 { break }    // key/API problem – stop hammering
        }
        return (wanted.count, downloaded, failures)
    }

    /// Every tile a route needs, both zoom levels in route order (start of the
    /// route first, so the first kilometres are ready quickly), each look in turn.
    static func routeKeys(_ route: [CLLocationCoordinate2D], themes: [MapTheme], zooms: [Int] = [15, 16],
                          radius: Int = 1, limit: Int = 3000) -> [Key] {
        var tagged: [(key: Key, progress: Double)] = []
        var seen = Set<Key>()
        for z in zooms.sorted(by: >) {
            for item in corridorWithProgress(route, zoom: z, radius: radius) where !seen.contains(item.key) {
                seen.insert(item.key)
                tagged.append(item)
            }
        }
        let ordered: [Key] = tagged.enumerated()
            .sorted { a, b in a.element.progress != b.element.progress ? a.element.progress < b.element.progress : a.offset < b.offset }
            .map { $0.element.key }
        let keys: [Key] = Array(ordered.prefix(limit))
        return themes.flatMap { theme in keys.map { Key(z: $0.z, x: $0.x, y: $0.y, theme: theme) } }
    }

    /// How many of a route's tiles are saved on the phone, and when the
    /// oldest of them was downloaded (it's deleted first, after `AppSettings.mapKeepDays`).
    func savedCount(route: [CLLocationCoordinate2D], themes: [MapTheme], limit: Int) -> (saved: Int, total: Int, oldest: Date?) {
        let keys = Self.routeKeys(route, themes: themes, limit: limit)
        var saved = 0
        var oldest: Date?
        for key in keys {
            let values = try? fileURL(key).resourceValues(forKeys: [.contentModificationDateKey])
            guard let date = values?.contentModificationDate else { continue }
            saved += 1
            if oldest == nil || date < oldest! { oldest = date }
        }
        return (saved, keys.count, oldest)
    }

    /// Tile keys within `radius` tiles of the route at zoom `z`, in route order.
    static func corridor(_ route: [CLLocationCoordinate2D], zoom z: Int, radius: Int) -> [Key] {
        corridorWithProgress(route, zoom: z, radius: radius).map(\.key)
    }

    /// Same, with how far along the route (0…1) each tile is first needed.
    static func corridorWithProgress(_ route: [CLLocationCoordinate2D], zoom z: Int,
                                     radius: Int) -> [(key: Key, progress: Double)] {
        var keys: [(key: Key, progress: Double)] = []
        var seen = Set<Key>()
        let count = Double(max(1, route.count))
        var progress = 0.0
        func add(_ c: CLLocationCoordinate2D) {
            let p = worldPixel(c, zoom: Double(z))
            let tx = Int(floor(p.x / 256)), ty = Int(floor(p.y / 256))
            let n = 1 << z
            for dy in -radius...radius {
                for dx in -radius...radius {
                    let key = Key(z: z, x: (tx + dx + n) % n, y: ty + dy)
                    guard key.y >= 0 && key.y < n, !seen.contains(key) else { continue }
                    seen.insert(key)
                    keys.append((key, progress))
                }
            }
        }
        var previous: CLLocationCoordinate2D?
        for (index, c) in route.enumerated() {
            if let a = previous {
                // Walk long segments in steps of a quarter tile so none are skipped.
                let pa = worldPixel(a, zoom: Double(z)), pb = worldPixel(c, zoom: Double(z))
                let steps = Int(max(abs(pb.x - pa.x), abs(pb.y - pa.y)) / 64)
                if steps > 1 {
                    for i in 1..<steps {
                        let t = Double(i) / Double(steps)
                        progress = (Double(index - 1) + t) / count
                        add(CLLocationCoordinate2D(latitude: a.latitude + (c.latitude - a.latitude) * t,
                                                   longitude: a.longitude + (c.longitude - a.longitude) * t))
                    }
                }
            }
            progress = Double(index) / count
            add(c)
            previous = c
        }
        return keys
    }

    // MARK: Web Mercator

    /// Position in "world pixels" (256 × 2^zoom across) for a coordinate.
    static func worldPixel(_ c: CLLocationCoordinate2D, zoom: Double) -> CGPoint {
        let scale = 256 * pow(2, zoom)
        let lat = max(-85.05, min(85.05, c.latitude)) * .pi / 180
        let x = (c.longitude + 180) / 360 * scale
        let y = (1 - log(tan(lat) + 1 / cos(lat)) / .pi) / 2 * scale
        return CGPoint(x: x, y: y)
    }

    // MARK: Google Map Tiles API

    private func download(_ key: Key, urgent: Bool = false) async -> Bool {
        do {
            let session = try await sessionToken(key.theme)
            let apiKey = AppSettings.googleApiKey
            var comps = URLComponents(string: "https://tile.googleapis.com/v1/2dtiles/\(key.z)/\(key.x)/\(key.y)")!
            comps.queryItems = [URLQueryItem(name: "session", value: session), URLQueryItem(name: "key", value: apiKey)]
            var req = URLRequest(url: comps.url!)
            Self.addBundleHeader(&req)
            let (data, response) = try await (urgent ? urgentSession : urlSession).data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 || status == 403 {
                // Expired session or key problem: get a fresh session next time.
                UserDefaults.standard.removeObject(forKey: sessionKey(key.theme))
                setError("Map tiles: Google refused (\(status)). Enable \"Map Tiles API\" for your key.")
                return false
            }
            if status == 200 { ApiUsage.record(.mapTiles) }
            guard status == 200, let image = UIImage(data: data) else { return false }
            try? data.write(to: fileURL(key), options: .atomic)
            if let ready = image.preparingForDisplay() { remember(key, ready) }
            setError(nil)
            return true
        } catch {
            setError("Map tiles: \(error.localizedDescription)")
            return false
        }
    }

    private func sessionKey(_ theme: MapTheme) -> String { "mapTilesSession.\(theme.styleVersion)" }
    private func sessionExpiryKey(_ theme: MapTheme) -> String { "mapTilesSessionExpiry.\(theme.styleVersion)" }

    private func sessionToken(_ theme: MapTheme) async throws -> String {
        let d = UserDefaults.standard
        if let token = d.string(forKey: sessionKey(theme)),
           d.double(forKey: sessionExpiryKey(theme)) > Date().timeIntervalSince1970 + 3600 {
            return token
        }
        let apiKey = AppSettings.googleApiKey
        guard !apiKey.isEmpty else { throw RoutesAPIError.missingKey }
        var req = URLRequest(url: URL(string: "https://tile.googleapis.com/v1/createSession?key=\(apiKey)")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        Self.addBundleHeader(&req)
        let body: [String: Any] = [
            "mapType": "roadmap",
            "language": "en-US",
            "region": "NP",
            "styles": theme == .dark ? Self.darkStyle : Self.lightStyle,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await urlSession.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        struct SessionResponse: Decodable { var session: String; var expiry: String? }
        guard status == 200, let parsed = try? JSONDecoder().decode(SessionResponse.self, from: data) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "MapTiles", code: status,
                          userInfo: [NSLocalizedDescriptionKey: "createSession failed (\(status)) \(text.prefix(160))"])
        }
        let expiry = Double(parsed.expiry ?? "") ?? Date().addingTimeInterval(86_400 * 10).timeIntervalSince1970
        d.set(parsed.session, forKey: sessionKey(theme))
        d.set(expiry, forKey: sessionExpiryKey(theme))
        return parsed.session
    }

    /// Fetches the copyright line for the route area (shown on the dash).
    private func updateAttribution(route: [CLLocationCoordinate2D], theme: MapTheme) async {
        guard let session = try? await sessionToken(theme) else { return }
        let lats = route.map(\.latitude), lons = route.map(\.longitude)
        guard let north = lats.max(), let south = lats.min(), let east = lons.max(), let west = lons.min() else { return }
        var comps = URLComponents(string: "https://tile.googleapis.com/tile/v1/viewport")!
        comps.queryItems = [
            URLQueryItem(name: "session", value: session),
            URLQueryItem(name: "key", value: AppSettings.googleApiKey),
            URLQueryItem(name: "zoom", value: "15"),
            URLQueryItem(name: "north", value: String(north)),
            URLQueryItem(name: "south", value: String(south)),
            URLQueryItem(name: "east", value: String(east)),
            URLQueryItem(name: "west", value: String(west)),
        ]
        var req = URLRequest(url: comps.url!)
        Self.addBundleHeader(&req)
        struct Viewport: Decodable { var copyright: String? }
        if let fetched = try? await urlSession.data(for: req),
           let text = (try? JSONDecoder().decode(Viewport.self, from: fetched.0))?.copyright, !text.isEmpty {
            setAttribution(text)
        }
    }

    private static func addBundleHeader(_ req: inout URLRequest) {
        if let bundleID = Bundle.main.bundleIdentifier {
            req.setValue(bundleID, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        }
    }

    /// Tiles are deleted after the rider's setting (7, 14 or 30 days).
    private func purgeOldTiles() {
        let fm = FileManager.default
        let days: Double = Double(AppSettings.mapKeepDays)
        let cutoff = Date().addingTimeInterval(-days * 86_400)
        for theme in MapTheme.allCases {
            guard let files = try? fm.contentsOfDirectory(at: cacheDir(theme), includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for file in files {
                let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                if date < cutoff { try? fm.removeItem(at: file) }
            }
        }
    }

    func cacheSizeText() -> String {
        let fm = FileManager.default
        let files = MapTheme.allCases.flatMap { theme in
            (try? fm.contentsOfDirectory(at: cacheDir(theme), includingPropertiesForKeys: [.fileSizeKey])) ?? []
        }
        let bytes = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        return "\(files.count) tiles, \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))"
    }

    func clearCache() {
        lock.lock()
        memory.removeAll()
        memoryOrder.removeAll()
        lock.unlock()
        for theme in MapTheme.allCases {
            try? FileManager.default.removeItem(at: cacheDir(theme))
            try? FileManager.default.createDirectory(at: cacheDir(theme), withIntermediateDirectories: true)
        }
    }

    /// Dark map that suits the black dash and stays readable in sunlight.
    private static let darkStyle: [[String: Any]] = [
        ["elementType": "geometry", "stylers": [["color": "#1c1c1e"]]],
        ["elementType": "labels.icon", "stylers": [["visibility": "off"]]],
        ["elementType": "labels.text.fill", "stylers": [["color": "#d0d0d0"]]],
        ["elementType": "labels.text.stroke", "stylers": [["color": "#1c1c1e"]]],
        ["featureType": "poi", "stylers": [["visibility": "off"]]],
        ["featureType": "transit", "stylers": [["visibility": "off"]]],
        ["featureType": "road", "elementType": "geometry", "stylers": [["color": "#4a4a4c"]]],
        ["featureType": "road.arterial", "elementType": "geometry", "stylers": [["color": "#5c5c5e"]]],
        ["featureType": "road.highway", "elementType": "geometry", "stylers": [["color": "#7a7a7c"]]],
        ["featureType": "water", "elementType": "geometry", "stylers": [["color": "#0b2540"]]],
        ["featureType": "landscape.natural", "elementType": "geometry", "stylers": [["color": "#1f2a1f"]]],
    ]

    /// Light map for the dash's day look: Google's normal colours, without
    /// shop/transit clutter so roads and names stand out.
    private static let lightStyle: [[String: Any]] = [
        ["elementType": "labels.icon", "stylers": [["visibility": "off"]]],
        ["featureType": "poi", "stylers": [["visibility": "off"]]],
        ["featureType": "transit", "stylers": [["visibility": "off"]]],
        ["featureType": "road", "elementType": "geometry.stroke", "stylers": [["color": "#b8b8b8"]]],
        ["featureType": "road.highway", "elementType": "geometry.fill", "stylers": [["color": "#ffd27a"]]],
    ]
}

/// Picks the dash map's look: the setting "Dark" / "Light", or "Auto",
/// which follows the sun at the rider's position (light from sunrise to
/// sunset). The dash's own auto mode uses its light sensor, which the app
/// can't read, so sunrise/sunset is the closest match.
enum DashMapTheme {
    static let kathmandu = CLLocationCoordinate2D(latitude: 27.7172, longitude: 85.3240)

    static func current(at location: CLLocationCoordinate2D?, date: Date = Date()) -> MapTheme {
        switch AppSettings.dashMapTheme {
        case "dark": return .dark
        case "light": return .light
        default: return sunElevation(at: location ?? kathmandu, date: date) > 0 ? .light : .dark
        }
    }

    /// Looks to download for a route: the one in use first; both in Auto
    /// (a ride can run past sunset).
    static func prefetchThemes(at location: CLLocationCoordinate2D?) -> [MapTheme] {
        let now = current(at: location)
        guard AppSettings.dashMapTheme == "auto" else { return [now] }
        return [now, now == .dark ? .light : .dark]
    }

    /// Sun height above the horizon in degrees (NOAA approximation, ±0.5°).
    static func sunElevation(at c: CLLocationCoordinate2D, date: Date) -> Double {
        let rad = Double.pi / 180
        let days = date.timeIntervalSince1970 / 86_400 - 10_957.5        // since J2000.0
        let meanLongitude = normalized(280.460 + 0.9856474 * days)
        let meanAnomaly = normalized(357.528 + 0.9856003 * days) * rad
        let eclipticLongitude = (meanLongitude + 1.915 * sin(meanAnomaly) + 0.020 * sin(2 * meanAnomaly)) * rad
        let obliquity = (23.439 - 0.0000004 * days) * rad
        let declination = asin(sin(obliquity) * sin(eclipticLongitude))
        let rightAscension = atan2(cos(obliquity) * sin(eclipticLongitude), cos(eclipticLongitude))
        let siderealDegrees = normalized(280.46061837 + 360.98564736629 * days + c.longitude)
        let hourAngle = siderealDegrees * rad - rightAscension
        let latitude = c.latitude * rad
        let sinElevation = sin(latitude) * sin(declination) + cos(latitude) * cos(declination) * cos(hourAngle)
        return asin(max(-1, min(1, sinElevation))) / rad
    }

    private static func normalized(_ degrees: Double) -> Double {
        let r = degrees.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }
}
