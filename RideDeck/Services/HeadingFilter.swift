import Foundation

/// Decides when the dash map may turn. Standing still between buildings,
/// GPS now and then reports one or two fixes "moving" sideways, which used
/// to turn the map at every other stop (seen on the bike 2026-12-29).
///
/// Bends arrive as small steps and are followed at once. A big jump has to
/// be repeated by the next fixes: twice normally, four times when it's slow
/// and doesn't fit the route.
struct HeadingFilter {
    private(set) var heading: Double = -1
    private var candidate: Double = 0
    private var agreeing = 0
    private var lastTime: TimeInterval = 0

    static let followAtOnce: Double = 35
    static let sameDirection: Double = 30
    /// Fixes further apart than this don't confirm each other.
    static let maxGap: TimeInterval = 6

    mutating func reset() { self = HeadingFilter() }

    /// `routeHeadings`: where the route goes here and just ahead (empty
    /// without a route or off it).
    mutating func add(course: Double, speedKmh: Double, time: TimeInterval, routeHeadings: [Double]) {
        if heading < 0 || Self.difference(course, heading) <= Self.followAtOnce {
            heading = course
            agreeing = 0
            return
        }
        let confirms = agreeing > 0 && time - lastTime <= Self.maxGap
            && Self.difference(course, candidate) <= Self.sameDirection
        agreeing = confirms ? agreeing + 1 : 1
        candidate = course
        lastTime = time
        let fitsRoute = routeHeadings.contains { Self.difference($0, course) <= 40 }
        let needed = speedKmh >= 20 || fitsRoute ? 2 : 4
        if agreeing >= needed {
            heading = course
            agreeing = 0
        }
    }

    /// 0…180 degrees.
    static func difference(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return d > 180 ? 360 - d : d
    }
}
