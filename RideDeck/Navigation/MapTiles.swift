import UIKit
import CoreLocation

/// Google Map Tiles API (2D roadmap tiles, dark style) for the dash map.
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

    private let styleVersion = "dark-v1"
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
    private let cacheDir: URL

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
        cacheDir = caches.appendingPathComponent("MapTiles/\(styleVersion)", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        DispatchQueue.global(qos: .utility).async { self.purgeOldTiles() }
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
        cacheDir.appendingPathComponent("\(key.z)_\(key.x)_\(key.y).png")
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
    func prefetch(route: [CLLocationCoordinate2D], zooms: [Int] = [15, 16], radius: Int = 1,
                  limit: Int = 3000) async -> (needed: Int, downloaded: Int, failed: Int) {
        guard AppSettings.dashMapTiles, route.count > 1, !AppSettings.googleApiKey.isEmpty else { return (0, 0, 0) }
        // Both zoom levels in route order (start of the route first), so the
        // first kilometres are ready quickly instead of all of zoom 15 first.
        var tagged: [(key: Key, progress: Double)] = []
        var seen = Set<Key>()
        for z in zooms.sorted(by: >) {
            for item in Self.corridorWithProgress(route, zoom: z, radius: radius) where !seen.contains(item.key) {
                seen.insert(item.key)
                tagged.append(item)
            }
        }
        let ordered = tagged.enumerated()
            .sorted { a, b in a.element.progress != b.element.progress ? a.element.progress < b.element.progress : a.offset < b.offset }
            .map { $0.element.key }
        let wanted = Array(ordered.prefix(limit))
        let missing = wanted.filter { !FileManager.default.fileExists(atPath: fileURL($0).path) }
        await updateAttribution(route: route)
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
            if failures > 20 && downloaded == 0 { break }    // key/API problem – stop hammering
        }
        return (wanted.count, downloaded, failures)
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
            let session = try await sessionToken()
            let apiKey = AppSettings.googleApiKey
            var comps = URLComponents(string: "https://tile.googleapis.com/v1/2dtiles/\(key.z)/\(key.x)/\(key.y)")!
            comps.queryItems = [URLQueryItem(name: "session", value: session), URLQueryItem(name: "key", value: apiKey)]
            var req = URLRequest(url: comps.url!)
            Self.addBundleHeader(&req)
            let (data, response) = try await (urgent ? urgentSession : urlSession).data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 || status == 403 {
                // Expired session or key problem: get a fresh session next time.
                UserDefaults.standard.removeObject(forKey: sessionKey)
                setError("Map tiles: Google refused (\(status)). Enable \"Map Tiles API\" for your key.")
                return false
            }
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

    private var sessionKey: String { "mapTilesSession.\(styleVersion)" }
    private var sessionExpiryKey: String { "mapTilesSessionExpiry.\(styleVersion)" }

    private func sessionToken() async throws -> String {
        let d = UserDefaults.standard
        if let token = d.string(forKey: sessionKey),
           d.double(forKey: sessionExpiryKey) > Date().timeIntervalSince1970 + 3600 {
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
            "styles": Self.darkStyle,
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
        d.set(parsed.session, forKey: sessionKey)
        d.set(expiry, forKey: sessionExpiryKey)
        return parsed.session
    }

    /// Fetches the copyright line for the route area (shown on the dash).
    private func updateAttribution(route: [CLLocationCoordinate2D]) async {
        guard let session = try? await sessionToken() else { return }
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

    /// Tiles are refreshed after two weeks.
    private func purgeOldTiles() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-14 * 86_400)
        for file in files {
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if date < cutoff { try? fm.removeItem(at: file) }
        }
    }

    func cacheSizeText() -> String {
        let files = (try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let bytes = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        return "\(files.count) tiles, \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))"
    }

    func clearCache() {
        lock.lock()
        memory.removeAll()
        memoryOrder.removeAll()
        lock.unlock()
        try? FileManager.default.removeItem(at: cacheDir)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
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
}
