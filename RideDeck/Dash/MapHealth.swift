import Foundation

/// Collects how fresh the dash map is, for the connection log.
struct MapHealth {
    private var since: TimeInterval = 0
    private var lastFix: TimeInterval = 0
    private var fixes = 0
    private var longestGap: TimeInterval = 0
    private var oldest: TimeInterval = 0
    private var frames = 0
    private var drawTotal: TimeInterval = 0
    private var drawMax: TimeInterval = 0

    mutating func addFrame(seconds: TimeInterval) {
        frames += 1
        drawTotal += seconds
        drawMax = max(drawMax, seconds)
    }

    /// Returns a log line every 30 seconds.
    mutating func addFix(age: TimeInterval, accuracy: Double, speedKmh: Double, course: Double,
                         heading: Double, now: TimeInterval) -> String? {
        if since == 0 || now - lastFix > 60 { self = MapHealth(); since = now; lastFix = now }
        longestGap = max(longestGap, now - lastFix)
        lastFix = now
        fixes += 1
        oldest = max(oldest, age)
        guard now - since >= 30 else { return nil }
        let average: Double = frames > 0 ? drawTotal / Double(frames) * 1000 : 0
        let line = String(format: "Map: %d GPS fixes in %.0f s, longest gap %.1f s, up to %.1f s old, ±%.0f m, %.0f km/h, course %.0f, map %.0f, picture made in %.0f ms (max %.0f)",
                          fixes, now - since, longestGap, oldest, accuracy, speedKmh, course, heading,
                          average, drawMax * 1000)
        self = MapHealth()
        since = now
        lastFix = now
        return line
    }
}
