import UIKit
import CoreLocation

/// A traffic tile ready to draw, plus where it has colour.
struct TrafficTile {
    var image: UIImage
    /// Opacity of each of the 256 × 256 pixels, top row first.
    var alpha: [UInt8]

    func isCovered(x: Int, y: Int) -> Bool {
        guard x >= 0, y >= 0, x < 256, y < 256 else { return false }
        return alpha[y * 256 + x] > 100
    }
}

/// Google's live traffic colours for the dash map (Map Tiles API, traffic
/// layer as a see-through overlay).
///
/// Kept apart from `MapTileStore` on purpose: traffic lives in memory only,
/// for minutes, so it can never replace or delete a saved trip's map. When
/// it can't be loaded the dash map is simply drawn without it.
final class TrafficTileStore {
    static let shared = TrafficTileStore()

    /// A tile is asked for again after this long…
    static let refreshAfter: TimeInterval = 5 * 60
    /// …and no longer shown after this long, so old traffic never looks live.
    static let hideAfter: TimeInterval = 10 * 60
    /// Traffic stops for the month at this many map tiles (all kinds), which
    /// leaves the rest of Google's free allowance to the map itself.
    static let monthlyStop = GoogleAPI.mapTiles.freePerMonth * 8 / 10

    struct Key: Hashable {
        var z: Int
        var x: Int
        var y: Int
    }

    /// `tile` is nil where Google has no traffic to show.
    private struct Entry {
        var tile: TrafficTile?
        var date: Date
    }

    enum Failure: Error {
        /// Google said no (key, quota, unsupported layer): wait longer.
        case refused(String)
    }

    /// Returns a tile's PNG, or nil where Google has no traffic tile.
    typealias Fetch = (Key) async throws -> Data?

    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]
    private var loading = false
    private var pausedUntil = Date.distantPast
    private var _status = "Not loaded yet"
    private let memoryLimit = 80
    private let now: () -> Date
    private let fetch: Fetch
    private let tilesUsed: () -> Int

    init(now: @escaping () -> Date = Date.init,
         tilesUsed: @escaping () -> Int = { ApiUsage.count(.mapTiles, month: ApiUsage.thisMonth) },
         fetch: Fetch? = nil) {
        self.now = now
        self.tilesUsed = tilesUsed
        if let fetch {
            self.fetch = fetch
        } else {
            let google = GoogleTrafficSource()
            self.fetch = { try await google.tile($0) }
        }
    }

    /// One line for the Dash page.
    var status: String {
        lock.lock(); defer { lock.unlock() }
        return _status
    }

    // MARK: Drawing side (any thread, never waits for the network)

    /// The tiles that are fresh enough to show (only those with colour). Missing or ageing ones are
    /// downloaded in the background, one batch at a time.
    func tiles(_ keys: [Key]) -> [Key: TrafficTile] {
        let time = now()
        lock.lock()
        var shown: [Key: TrafficTile] = [:]
        var wanted: [Key] = []
        for key in keys {
            let entry = entries[key]
            let age = entry.map { time.timeIntervalSince($0.date) } ?? .infinity
            if let entry, age < Self.hideAfter { shown[key] = entry.tile }
            if age >= Self.refreshAfter { wanted.append(key) }
        }
        let start = !wanted.isEmpty && !loading && time >= pausedUntil
        if start { loading = true }
        lock.unlock()
        if start {
            Task.detached(priority: .utility) { [self] in await load(wanted) }
        }
        return shown
    }

    // MARK: Loading

    private func load(_ keys: [Key]) async {
        if tilesUsed() >= Self.monthlyStop {
            finish(pause: 30 * 60, status: "Off: \(Self.monthlyStop.formatted()) map tiles used this month")
            return
        }
        var index = 0
        while index < keys.count {
            let batch = Array(keys[index..<min(index + 4, keys.count)])
            index += batch.count
            do {
                try await withThrowingTaskGroup(of: (Key, TrafficTile?).self) { group in
                    for key in batch {
                        group.addTask {
                            guard let data = try await self.fetch(key) else { return (key, nil) }
                            return (key, try Self.decode(data))
                        }
                    }
                    for try await (key, tile) in group { store(key, tile) }
                }
            } catch Failure.refused(let reason) {
                finish(pause: 10 * 60, status: "Not available: \(reason)")
                return
            } catch {
                finish(pause: 30, status: "No connection, trying again")
                return
            }
        }
        finish(pause: 0, status: "Updated \(Fmt.clock(now()))")
    }

    private func store(_ key: Key, _ tile: TrafficTile?) {
        let time = now()
        lock.lock()
        entries[key] = Entry(tile: tile, date: time)
        if entries.count > memoryLimit {
            let oldest = entries.sorted { $0.value.date < $1.value.date }.prefix(entries.count - memoryLimit)
            for item in oldest { entries[item.key] = nil }
        }
        lock.unlock()
    }

    private func finish(pause: TimeInterval, status: String) {
        let time = now()
        lock.lock()
        loading = false
        pausedUntil = time.addingTimeInterval(pause)
        // Log changes only: "Updated 09:12" → "Updated 09:17" isn't news.
        let kind = status.prefix(7)
        let changed = _status.prefix(7) != kind
        _status = status
        lock.unlock()
        if changed { DashLog.shared.add("Traffic: \(status)") }
    }

    /// Decodes a tile and makes sure it really is see-through: a solid
    /// picture would cover the whole map, so it is refused.
    private static func decode(_ data: Data) throws -> TrafficTile {
        guard let image = UIImage(data: data)?.cgImage else { throw Failure.refused("unreadable picture") }
        let side = 256
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let copy: CGImage? = pixels.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return ctx.makeImage()
        }
        guard let copy else { throw Failure.refused("unreadable picture") }
        var alpha = [UInt8](repeating: 0, count: side * side)
        var solid = 0
        for i in 0..<alpha.count {
            let a: UInt8 = pixels[i * 4 + 3]
            alpha[i] = a
            if a > 230 { solid += 1 }
        }
        if solid > side * side * 9 / 10 { throw Failure.refused("Google sent a solid picture") }
        return TrafficTile(image: UIImage(cgImage: copy), alpha: alpha)
    }
}

/// Downloads traffic tiles from Google. The session is made anew every few
/// minutes (not billed), so the colours can't be tied to an old one.
private actor GoogleTrafficSource {
    private let urlSession: URLSession
    private var session: Task<String, Error>?
    private var sessionDate = Date.distantPast

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.httpMaximumConnectionsPerHost = 4
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        urlSession = URLSession(configuration: config)
    }

    func tile(_ key: TrafficTileStore.Key) async throws -> Data? {
        let token = try await sessionToken()
        var comps = URLComponents(string: "https://tile.googleapis.com/v1/2dtiles/\(key.z)/\(key.x)/\(key.y)")!
        comps.queryItems = [URLQueryItem(name: "session", value: token),
                            URLQueryItem(name: "key", value: AppSettings.googleApiKey)]
        var req = URLRequest(url: comps.url!)
        MapTileStore.addBundleHeader(&req)
        let (data, response) = try await urlSession.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200:
            ApiUsage.record(.mapTiles)
            return data
        case 204, 404:
            return nil          // no traffic information here
        case 400..<500:
            session = nil
            throw TrafficTileStore.Failure.refused("Google answered \(status)")
        default:
            throw URLError(.badServerResponse)
        }
    }

    /// Tiles asked for together share one session request.
    private func sessionToken() async throws -> String {
        if let session, Date().timeIntervalSince(sessionDate) < TrafficTileStore.refreshAfter {
            return try await session.value
        }
        let task = Task { try await self.createSession() }
        session = task
        sessionDate = Date()
        do {
            return try await task.value
        } catch {
            session = nil
            throw error
        }
    }

    private func createSession() async throws -> String {
        let apiKey = AppSettings.googleApiKey
        guard !apiKey.isEmpty else { throw TrafficTileStore.Failure.refused("no Google key") }
        var req = URLRequest(url: URL(string: "https://tile.googleapis.com/v1/createSession?key=\(apiKey)")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        MapTileStore.addBundleHeader(&req)
        let body: [String: Any] = [
            "mapType": "roadmap",
            "language": "en-US",
            "region": "NP",
            "layerTypes": ["layerTraffic"],
            "overlay": true,        // only the traffic, without the map under it
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await urlSession.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        struct Answer: Decodable { var session: String }
        if status == 200, let answer = try? JSONDecoder().decode(Answer.self, from: data) { return answer.session }
        if (400..<500).contains(status) {
            throw TrafficTileStore.Failure.refused("Google refused the traffic layer (\(status))")
        }
        throw URLError(.badServerResponse)
    }
}
