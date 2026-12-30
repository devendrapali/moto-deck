import Foundation
import CoreLocation

struct PlaceResult: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var address: String
    var coordinate: CLLocationCoordinate2D

    static func == (a: PlaceResult, b: PlaceResult) -> Bool { a.id == b.id }
}

/// Google place search (Places API "New" Text Search) and reverse geocoding
/// (Geocoding API) for the route planner map. Same key as routing.
enum PlacesAPI {
    enum PlacesError: LocalizedError {
        case http(Int, String)
        var errorDescription: String? {
            switch self {
            case .http(let code, let message): return "Google search error \(code): \(message)"
            }
        }
    }

    /// Finds places matching `query`, preferring results near `near`.
    static func search(_ query: String, near: CLLocationCoordinate2D?) async throws -> [PlaceResult] {
        var body: [String: Any] = ["textQuery": query, "languageCode": "en"]
        if let near {
            body["locationBias"] = ["circle": ["center": ["latitude": near.latitude, "longitude": near.longitude],
                                               "radius": 50_000.0]]
        }
        return try await textSearch(body, fields: "places.displayName,places.formattedAddress,places.location", limit: 8)
    }

    static let fuelPageSize = 20

    /// The nearest open-for-business fuel stations around `near` (same price
    /// as a normal search: one "Text Search Pro" request).
    static func fuelStations(near: CLLocationCoordinate2D) async throws -> [PlaceResult] {
        let center: [String: Any] = ["latitude": near.latitude, "longitude": near.longitude]
        let body: [String: Any] = ["textQuery": "petrol station", "languageCode": "en",
                                   "includedType": "gas_station", "strictTypeFiltering": true,
                                   "rankPreference": "DISTANCE", "pageSize": fuelPageSize,
                                   "locationBias": ["circle": ["center": center, "radius": 50_000.0] as [String: Any]]]
        return try await textSearch(body, fields: "places.displayName,places.location,places.businessStatus", limit: fuelPageSize)
    }

    /// One Text Search request. Places Google marks as closed are left out.
    private static func textSearch(_ body: [String: Any], fields: String, limit: Int) async throws -> [PlaceResult] {
        let key = AppSettings.googleApiKey
        guard !key.isEmpty else { throw RoutesAPIError.missingKey }
        var req = URLRequest(url: URL(string: "https://places.googleapis.com/v1/places:searchText")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "X-Goog-Api-Key")
        req.setValue(fields, forHTTPHeaderField: "X-Goog-FieldMask")
        addBundleHeader(&req)
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        struct Response: Decodable {
            struct Place: Decodable {
                struct Name: Decodable { var text: String? }
                struct Loc: Decodable { var latitude: Double?; var longitude: Double? }
                var displayName: Name?
                var formattedAddress: String?
                var location: Loc?
                var businessStatus: String?
            }
            var places: [Place]?
        }
        struct ErrorBody: Decodable {
            struct Inner: Decodable { var message: String? }
            var error: Inner?
        }

        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let message = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error?.message ?? ""
            throw PlacesError.http(status, message.isEmpty ? "Enable \"Places API (New)\" for your key." : message)
        }
        ApiUsage.record(.places)
        let places = (try JSONDecoder().decode(Response.self, from: data).places) ?? []
        return places.prefix(limit).compactMap { p -> PlaceResult? in
            if let status = p.businessStatus, status.hasPrefix("CLOSED") { return nil }
            guard let lat = p.location?.latitude, let lon = p.location?.longitude else { return nil }
            return PlaceResult(name: p.displayName?.text ?? p.formattedAddress ?? "Place",
                               address: p.formattedAddress ?? "",
                               coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
        }
    }

    /// Short name for a dropped pin, or nil if Google can't say.
    static func reverseGeocode(_ c: CLLocationCoordinate2D) async -> String? {
        let key = AppSettings.googleApiKey
        guard !key.isEmpty else { return nil }
        var comps = URLComponents(string: "https://maps.googleapis.com/maps/api/geocode/json")!
        comps.queryItems = [
            URLQueryItem(name: "latlng", value: String(format: "%.6f,%.6f", c.latitude, c.longitude)),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "key", value: key),
        ]
        var req = URLRequest(url: comps.url!)
        req.timeoutInterval = 10
        addBundleHeader(&req)
        struct Response: Decodable {
            struct Result: Decodable { var formatted_address: String? }
            var results: [Result]?
            var status: String?
        }
        guard let fetched = try? await URLSession.shared.data(for: req),
              let parsed = try? JSONDecoder().decode(Response.self, from: fetched.0) else { return nil }
        // Answers 200 even when refused; only real answers are billed.
        if parsed.status == "OK" || parsed.status == "ZERO_RESULTS" { ApiUsage.record(.geocoding) }
        guard parsed.status == "OK",
              let address = parsed.results?.first?.formatted_address else { return nil }
        return shortName(address)
    }

    /// "Thamel Marg, Kathmandu 44600, Nepal" → "Thamel Marg, Kathmandu";
    /// "M933+8HQ, Buddha Tole Marg, Lalitpur 44700, Nepal" → "Buddha Tole Marg, Lalitpur"
    /// (Google puts a Plus Code first where a spot has no street address).
    static func shortName(_ address: String) -> String {
        let plusCode = #"^[23456789CFGHJMPQRVWX]{4,8}\+[23456789CFGHJMPQRVWX]{0,3}\s*"#
        let parts: [String] = address.split(separator: ",")
            .map { (part: Substring) -> String in
                part.trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(of: plusCode, with: "", options: .regularExpression)
                    .replacingOccurrences(of: #"\s*\d{5}$"#, with: "", options: .regularExpression)
            }
            .filter { !$0.isEmpty }
        let short = parts.prefix(2).joined(separator: ", ")
        return short.isEmpty ? address : short
    }

    /// "27.717200, 85.324000" – the form RoutesAPI understands as a coordinate.
    static func query(for c: CLLocationCoordinate2D) -> String {
        String(format: "%.6f, %.6f", c.latitude, c.longitude)
    }

    private static func addBundleHeader(_ req: inout URLRequest) {
        if let bundleID = Bundle.main.bundleIdentifier {
            req.setValue(bundleID, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        }
    }
}
