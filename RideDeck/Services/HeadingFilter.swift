import Foundation

/// Decides which way is up on the dash map.
///
/// - Moving: follows the GPS course. Bends are followed at once; a big jump
///   needs a second fix that agrees, or a fit with the route. (Standing
///   still between buildings, GPS now and then reports a fix or two "moving"
///   sideways, which used to turn the map at stops, 2026-12-29.)
/// - Crawling in traffic there is no usable course, so the direction comes
///   from the ground really covered (20 m along the route, else 40 m). Without this the map
///   stayed the old way round for a minute after Gwarko (2026-12-29).
struct HeadingFilter {
    struct Fix {
        var latitude: Double
        var longitude: Double
        /// Metres.
        var accuracy: Double
        /// GPS course when it can be trusted (`Geo.reliableCourse`), else nil.
        var course: Double?
        var speedKmh: Double
        var time: TimeInterval
    }

    private(set) var heading: Double = -1
    private var candidate: Double = 0
    private var agreeing = 0
    private var lastJump: TimeInterval = 0
    private var lastFollowed: TimeInterval = 0
    private var trail: [Fix] = []

    static let followAtOnce: Double = 35
    static let sameDirection: Double = 30
    /// Fixes further apart than this don't confirm each other.
    static let maxGap: TimeInterval = 6

    mutating func reset() { self = HeadingFilter() }

    /// `routeHeadings`: where the route goes here and just ahead (empty
    /// without a route or off it).
    mutating func add(_ fix: Fix, routeHeadings: [Double]) {
        if let course = fix.course {
            follow(course, fix: fix, routeHeadings: routeHeadings)
        }
        followGround(fix, routeHeadings: routeHeadings)
    }

    // MARK: GPS course

    private mutating func follow(_ course: Double, fix: Fix, routeHeadings: [Double]) {
        if heading < 0 || Self.difference(course, heading) <= Self.followAtOnce {
            accept(course, at: fix.time)
            return
        }
        var confirms = false
        if agreeing > 0, fix.time - lastJump <= Self.maxGap {
            let step: Double = Self.turn(from: candidate, to: course)
            // In the middle of a corner the course keeps turning the same way.
            let stillTurning = fix.speedKmh >= 15 && abs(step) <= 60
                && step * Self.turn(from: heading, to: candidate) > 0
            confirms = abs(step) <= Self.sameDirection || stillTurning
        }
        agreeing = confirms ? agreeing + 1 : 1
        candidate = course
        lastJump = fix.time
        let fitsRoute = routeHeadings.contains { Self.difference($0, course) <= 40 }
        let needed: Int
        if fitsRoute && fix.speedKmh >= 15 { needed = 1 }
        else if fitsRoute || fix.speedKmh >= 20 { needed = 2 }
        else { needed = 4 }
        if agreeing >= needed { accept(course, at: fix.time) }
    }

    private mutating func accept(_ value: Double, at time: TimeInterval) {
        heading = value
        agreeing = 0
        lastFollowed = time
    }

    // MARK: Ground covered

    private mutating func followGround(_ fix: Fix, routeHeadings: [Double]) {
        guard fix.accuracy >= 0, fix.accuracy <= 20 else { return }
        if let last = trail.last, fix.time - last.time > 120 { trail.removeAll() }
        trail.append(fix)
        if trail.count > 300 { trail.removeFirst(trail.count - 300) }

        // The latest place that is far enough behind to give a direction.
        guard let near = trail.lastIndex(where: { Self.offset(from: $0, to: fix).distance >= 20 }) else { return }
        let direction: Double = Self.offset(from: trail[near], to: fix).direction
        let match = routeHeadings.filter { Self.difference($0, direction) <= 45 }
            .min { Self.difference($0, direction) < Self.difference($1, direction) }
        defer { if near > 150 { trail.removeFirst(near - 150) } }

        // A course followed in the last seconds is fresher than this.
        guard heading < 0 || fix.time - lastFollowed > 4 else { return }
        var target = direction
        if let match {
            target = match
        } else {
            // No route to back it up: could be GPS drift, so ask for more ground.
            guard let far = trail.lastIndex(where: { Self.offset(from: $0, to: fix).distance >= 40 }) else { return }
            target = Self.offset(from: trail[far], to: fix).direction
            guard Self.difference(target, direction) <= 45 else { return }
        }
        guard heading < 0 || Self.difference(target, heading) > 12 else { return }
        heading = target
        agreeing = 0
    }

    // MARK: Angles

    /// Metres and compass direction between two fixes (short distances).
    private static func offset(from a: Fix, to b: Fix) -> (distance: Double, direction: Double) {
        let north: Double = (b.latitude - a.latitude) * 111_195
        let east: Double = (b.longitude - a.longitude) * 111_195 * cos(b.latitude * .pi / 180)
        let degrees: Double = atan2(east, north) * 180 / .pi
        return ((north * north + east * east).squareRoot(), degrees < 0 ? degrees + 360 : degrees)
    }

    /// Signed turn in degrees, −180…180 (right = positive).
    static func turn(from a: Double, to b: Double) -> Double {
        let d: Double = (b - a).truncatingRemainder(dividingBy: 360)
        if d > 180 { return d - 360 }
        return d < -180 ? d + 360 : d
    }

    /// 0…180 degrees.
    static func difference(_ a: Double, _ b: Double) -> Double { abs(turn(from: a, to: b)) }
}
