import Foundation
import CoreLocation

/// A place handed to Moto Deck from the Google Maps app (share sheet, a
/// pasted link or a `motodeck://` link), ready to become the destination.
struct SharedPlace: Equatable {
    var id = UUID()
    var name: String
    var query: String                         // what Google Routes gets
    var coordinate: CLLocationCoordinate2D?
    /// Stops before this destination, in order, from a shared Google Maps
    /// directions link ("Kathmandu → Bhimdatta → Rishikesh → … → Leh").
    var via: [SharedPlace] = []

    static func == (a: SharedPlace, b: SharedPlace) -> Bool { a.id == b.id }
}

/// Reads Google Maps share links:
/// - short links (maps.app.goo.gl/…, goo.gl/maps/…) are expanded by asking
///   Google where they redirect – a plain web request, no API key, no cost;
/// - the expanded link carries coordinates (`q=27.65,85.35`, `@27.65,85.35`,
///   `!3d27.65!4d85.35`) or a place name / address (`q=Name, address`,
///   `/place/Name/`), which Google Routes accepts as it is.
enum GoogleMapsShare {
    enum ShareError: LocalizedError {
        case noLink
        case notGoogleMaps
        case unreadable

        var errorDescription: String? {
            switch self {
            case .noLink: return "No Google Maps link found. In Google Maps tap Share, then Moto Deck (or Copy and paste it here)."
            case .notGoogleMaps: return "That link isn't from Google Maps."
            case .unreadable: return "Couldn't read a place from that Google Maps link."
            }
        }
    }

    /// The first web link in a shared text, e.g. "Boudha Stupa\nhttps://maps.app.goo.gl/…".
    static func firstLink(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, options: [], range: range).compactMap(\.url)
            .first { $0.scheme == "http" || $0.scheme == "https" }
    }

    /// True if the text looks like it holds a Google Maps link.
    static func looksLikeMapsLink(_ text: String) -> Bool {
        guard let url = firstLink(in: text) else { return false }
        return isGoogleMaps(url)
    }

    static func isGoogleMaps(_ url: URL) -> Bool {
        let host = (url.host ?? "").lowercased()
        if host == "maps.app.goo.gl" || (host == "goo.gl" && url.path.hasPrefix("/maps")) { return true }
        if host.hasPrefix("maps.google.") { return true }
        if host.contains("google.") && url.path.hasPrefix("/maps") { return true }
        return false
    }

    /// Turns shared text (or a bare link) into a place. Text shared next to
    /// the link (Google Maps puts the place's name there) names a dropped pin.
    static func resolve(text: String) async throws -> SharedPlace {
        guard let link = firstLink(in: text) else { throw ShareError.noLink }
        guard isGoogleMaps(link) else { throw ShareError.notGoogleMaps }
        let expanded = try await expand(link)
        let label = nameNextToLink(text, link: link)
        guard var place = parse(expanded) else { throw ShareError.unreadable }
        if let label, place.name.isEmpty || place.name.hasPrefix("Pin ") { place.name = label }
        return place
    }

    /// Follows short-link redirects (up to 4) without loading Google Maps itself.
    static func expand(_ url: URL) async throws -> URL {
        var current = url
        for _ in 0..<4 {
            let host = (current.host ?? "").lowercased()
            let isShort = host == "maps.app.goo.gl" || host == "goo.gl" || host == "g.co"
            guard isShort else { return current }
            var req = URLRequest(url: current)
            req.httpMethod = "GET"
            req.timeoutInterval = 15
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148",
                         forHTTPHeaderField: "User-Agent")
            let (_, response) = try await RedirectCatcher.session.data(for: req)
            guard let http = response as? HTTPURLResponse,
                  (300...399).contains(http.statusCode),
                  let location = http.value(forHTTPHeaderField: "Location"),
                  let next = URL(string: location, relativeTo: current)?.absoluteURL else {
                return current
            }
            current = next
        }
        return current
    }

    /// Reads a place from an expanded Google Maps URL.
    static func parse(_ url: URL) -> SharedPlace? {
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var params: [String: String] = [:]
        for item in comps?.queryItems ?? [] where params[item.name] == nil {
            // Google writes spaces as "+" in these links.
            params[item.name] = item.value?.replacingOccurrences(of: "+", with: " ")
        }
        let path = url.path
        let segments = path.split(separator: "/").map { decode(String($0)) }

        // Name from /maps/place/<name>/…
        var placeName = ""
        if let i = segments.firstIndex(of: "place"), i + 1 < segments.count, !segments[i + 1].hasPrefix("@") {
            placeName = segments[i + 1]
        }

        // 0. Directions with several stops: keep every stop, in order, so
        //    Google plans the same trip (it used to keep only the last one).
        if let trip = parseDirections(url, params: params) { return trip }

        // 1. Exact place position inside the data blob: …!3d27.65!4d85.35
        if let c = coordinate(in: url.absoluteString, pattern: #"!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)"#) {
            return place(c, name: placeName)
        }
        // 2. Destination / search parameters
        for key in ["daddr", "destination", "q", "query", "ll", "center"] {
            guard let value = params[key]?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { continue }
            if let c = latLng(value) { return place(c, name: placeName) }
            if key == "ll" || key == "center" { continue }
            let name = placeName.isEmpty ? shortName(value) : placeName
            return SharedPlace(name: name, query: value, coordinate: nil)
        }
        // 3. Directions link: /maps/dir/<from>/<to>/@…
        if let i = segments.firstIndex(of: "dir") {
            let stops = segments[(i + 1)...].filter { !$0.hasPrefix("@") && !$0.hasPrefix("data=") && !$0.isEmpty }
            if let last = stops.last {
                if let c = latLng(last) { return place(c, name: "") }
                return SharedPlace(name: shortName(last), query: last, coordinate: nil)
            }
        }
        // 4. Search link: /maps/search/<text>/
        if let i = segments.firstIndex(of: "search"), i + 1 < segments.count {
            let value = segments[i + 1]
            if let c = latLng(value) { return place(c, name: "") }
            return SharedPlace(name: shortName(value), query: value, coordinate: nil)
        }
        // 5. Map centre: /@27.65,85.35,17z
        if let c = coordinate(in: path, pattern: #"@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)"#) {
            return place(c, name: placeName)
        }
        if !placeName.isEmpty { return SharedPlace(name: placeName, query: placeName, coordinate: nil) }
        return nil
    }

    // MARK: Directions links

    /// Stops of a directions link, without the start (Moto Deck always
    /// starts from where the rider is). Two shapes:
    /// - `?saddr=Kathmandu&daddr=Bhimdatta to:Rishikesh to:Leh&geocode=…`
    ///   (what maps.app.goo.gl expands to; `geocode` holds each stop's exact
    ///   position, start included);
    /// - `/maps/dir/<start>/<stop>/<stop>/@…/data=…!1d<lng>!2d<lat>…`.
    /// Returns nil for a one-stop link, which the normal rules handle.
    static func parseDirections(_ url: URL, params: [String: String]) -> SharedPlace? {
        var texts: [String] = []
        var positions: [CLLocationCoordinate2D?] = []
        var hasStart = false

        if let daddr = params["daddr"], daddr.contains(" to:") {
            texts = daddr.components(separatedBy: " to:")
            hasStart = !(params["saddr"] ?? "").isEmpty
            positions = (params["geocode"] ?? "").components(separatedBy: ";").map(geocodePosition)
        } else {
            let raw = url.path.components(separatedBy: "/")
            guard let i = raw.firstIndex(of: "dir") else { return nil }
            var parts: [String] = []
            for part in raw[(i + 1)...] {
                if part.hasPrefix("@") || part.hasPrefix("data=") { break }
                parts.append(decode(part))
            }
            while parts.last?.isEmpty == true { parts.removeLast() }
            guard parts.count >= 3 else { return nil }     // start + one stop: normal rules
            texts = Array(parts.dropFirst())
            positions = dataBlobPositions(url.absoluteString)
            if positions.count == parts.count { positions.removeFirst() }   // drop the start's
        }
        texts = texts.map { $0.trimmingCharacters(in: .whitespaces) }
        guard texts.count >= 2, !texts.contains(where: \.isEmpty) else { return nil }

        // Positions line up with the stops only if the counts match.
        if hasStart && positions.count == texts.count + 1 { positions.removeFirst() }
        if positions.count != texts.count { positions = Array(repeating: nil, count: texts.count) }

        let stops: [SharedPlace] = zip(texts, positions).map { text, position in
            if let c = position ?? latLng(text) {
                return SharedPlace(name: shortName(text), query: PlacesAPI.query(for: c), coordinate: c)
            }
            return SharedPlace(name: shortName(text), query: text, coordinate: nil)
        }
        guard var destination = stops.last else { return nil }
        destination.via = Array(stops.dropLast())
        return destination
    }

    /// One `geocode=` entry: base64 of a tiny protobuf with field 2 = lat and
    /// field 3 = lng as fixed32 millionths of a degree.
    static func geocodePosition(_ entry: String) -> CLLocationCoordinate2D? {
        var b64 = (entry.removingPercentEncoding ?? entry)
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64) else { return nil }
        let bytes = [UInt8](data)
        var lat: Int32?, lng: Int32?
        var i = 0
        while i + 5 <= bytes.count {
            let tag = bytes[i]
            guard tag & 0x07 == 5 else { break }           // only fixed32 fields come first
            let value = Int32(bitPattern: UInt32(bytes[i + 1]) | UInt32(bytes[i + 2]) << 8
                              | UInt32(bytes[i + 3]) << 16 | UInt32(bytes[i + 4]) << 24)
            if tag == 0x15 { lat = value }
            if tag == 0x1D { lng = value }
            i += 5
        }
        guard let lat, let lng else { return nil }
        let c = CLLocationCoordinate2D(latitude: Double(lat) / 1e6, longitude: Double(lng) / 1e6)
        guard abs(c.latitude) <= 90, abs(c.longitude) <= 180, !(c.latitude == 0 && c.longitude == 0) else { return nil }
        return c
    }

    /// Waypoint positions in a /dir/ link's data blob: …!1d<lng>!2d<lat>…
    static func dataBlobPositions(_ text: String) -> [CLLocationCoordinate2D?] {
        guard let regex = try? NSRegularExpression(pattern: #"!1d(-?\d+(?:\.\d+)?)!2d(-?\d+(?:\.\d+)?)"#) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).map { m -> CLLocationCoordinate2D? in
            guard let r1 = Range(m.range(at: 1), in: text), let r2 = Range(m.range(at: 2), in: text),
                  let lng = Double(text[r1]), let lat = Double(text[r2]) else { return nil }
            return CLLocationCoordinate2D(latitude: lat, longitude: lng)
        }
    }

    // MARK: Helpers

    private static func place(_ c: CLLocationCoordinate2D, name: String) -> SharedPlace {
        SharedPlace(name: name, query: PlacesAPI.query(for: c), coordinate: c)
    }

    /// "27.6534647,85.3551737" or "27.65, 85.35" → coordinate.
    static func latLng(_ text: String) -> CLLocationCoordinate2D? {
        let parts = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let lat = Double(parts[0]), let lng = Double(parts[1]),
              abs(lat) <= 90, abs(lng) <= 180 else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    private static func coordinate(in text: String, pattern: String) -> CLLocationCoordinate2D? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, range: range), m.numberOfRanges == 3,
              let r1 = Range(m.range(at: 1), in: text), let r2 = Range(m.range(at: 2), in: text),
              let lat = Double(text[r1]), let lng = Double(text[r2]),
              abs(lat) <= 90, abs(lng) <= 180 else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    private static func decode(_ s: String) -> String {
        (s.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? s)
    }

    /// "Boudhanath Stupa, Boudha, Kathmandu 44600" → "Boudhanath Stupa".
    private static func shortName(_ value: String) -> String {
        let first = value.split(separator: ",").first.map(String.init) ?? value
        return first.trimmingCharacters(in: .whitespaces)
    }

    /// Text shared next to the link (Google Maps puts the place name there).
    private static func nameNextToLink(_ text: String, link: URL) -> String? {
        let cleaned = text.replacingOccurrences(of: link.absoluteString, with: " ")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.lowercased().hasPrefix("http") }
        guard let first = cleaned.first, first.count <= 80,
              first.lowercased() != "dropped pin" else { return nil }   // let the app look up a street name
        return first
    }
}

/// URL session that reports redirects instead of following them, so a short
/// link can be expanded without downloading the Google Maps web page.
private final class RedirectCatcher: NSObject, URLSessionTaskDelegate {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config, delegate: RedirectCatcher(), delegateQueue: nil)
    }()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
