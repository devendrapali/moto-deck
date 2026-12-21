import Foundation

/// Checks which Google APIs the saved key may call, so a grey map or a
/// blank dash map can be traced to a missing API in Google Cloud Console.
/// "Maps SDK for iOS" has no web endpoint to probe; the phone map shows it.
enum GoogleKeyCheck {
    struct Result: Identifiable {
        var id: String { api }
        var api: String
        var usedFor: String
        var ok: Bool
        var detail: String
    }

    static func runAll() async -> [Result] {
        async let places: Result = check(api: "Places API (New)", usedFor: "search", request: placesRequest())
        async let geocode: Result = check(api: "Geocoding API", usedFor: "names for dropped pins", request: geocodeRequest(),
                                          billed: .geocoding)
        async let tiles: Result = check(api: "Map Tiles API", usedFor: "map on the dash", request: tilesRequest())
        return await [places, geocode, tiles]
    }

    /// `billed`: the test request counts toward that API's free allowance.
    /// (The Places test asks for IDs only and the tiles test only opens a
    /// session, which Google doesn't charge for.)
    private static func check(api: String, usedFor: String, request: URLRequest,
                              billed: GoogleAPI? = nil) async -> Result {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status: Int = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200, errorMessage(data).isEmpty, let billed { ApiUsage.record(billed) }
            let message: String = errorMessage(data)
            // The Geocoding API answers 200 with status REQUEST_DENIED.
            let ok: Bool = status == 200 && message.isEmpty
            let detail: String = ok ? "OK" : "Refused (\(status)) \(message)"
            return Result(api: api, usedFor: usedFor, ok: ok, detail: detail)
        } catch {
            return Result(api: api, usedFor: usedFor, ok: false, detail: error.localizedDescription)
        }
    }

    /// Google's error text, from either the new APIs' {"error":{"message"}}
    /// or the Geocoding API's {"status","error_message"}.
    private static func errorMessage(_ data: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
        if let error = object["error"] as? [String: Any] {
            return String(((error["message"] as? String) ?? "error").prefix(200))
        }
        if let status = object["status"] as? String, status != "OK", status != "ZERO_RESULTS" {
            let text: String = (object["error_message"] as? String) ?? ""
            return String("\(status) \(text)".prefix(200))
        }
        return ""
    }

    private static var key: String { AppSettings.googleApiKey }

    private static func withBundle(_ req: URLRequest) -> URLRequest {
        var req = req
        if let bundleID = Bundle.main.bundleIdentifier {
            req.setValue(bundleID, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        }
        return req
    }

    private static func placesRequest() -> URLRequest {
        var req = URLRequest(url: URL(string: "https://places.googleapis.com/v1/places:searchText")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "X-Goog-Api-Key")
        req.setValue("places.id", forHTTPHeaderField: "X-Goog-FieldMask")
        req.httpBody = Data(#"{"textQuery":"Bhaktapur Durbar Square","pageSize":1}"#.utf8)
        return withBundle(req)
    }

    private static func geocodeRequest() -> URLRequest {
        var comps = URLComponents(string: "https://maps.googleapis.com/maps/api/geocode/json")!
        comps.queryItems = [URLQueryItem(name: "latlng", value: "27.7172,85.3240"),
                            URLQueryItem(name: "key", value: key)]
        return withBundle(URLRequest(url: comps.url!))
    }

    private static func tilesRequest() -> URLRequest {
        var comps = URLComponents(string: "https://tile.googleapis.com/v1/createSession")!
        comps.queryItems = [URLQueryItem(name: "key", value: key)]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(#"{"mapType":"roadmap","language":"en-US","region":"NP"}"#.utf8)
        return withBundle(req)
    }
}
