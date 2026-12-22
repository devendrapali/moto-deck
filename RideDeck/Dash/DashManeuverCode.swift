import Foundation

/// Which turn icon the dash's round bubble shows for a Google maneuver.
///
/// Read from the turn icon test video of 2026-12-22 (codes 0x00–0x59; the
/// bubble was out of frame from 0x5A on). The anchor is 0x0B, which showed
/// roundabout exit "1" on a real ride. The icons pulse between red and an
/// outline, so a few left/right pairs are best guesses: "Check chosen
/// icons" (Dash → Turn icons) shows each one by name to confirm.
enum DashManeuverCode {
    static let straight: UInt8 = 0x09
    static let left: UInt8 = 0x14
    static let right: UInt8 = 0x15
    static let sharpLeft: UInt8 = 0x16
    static let sharpRight: UInt8 = 0x17
    static let slightLeft: UInt8 = 0x18
    static let slightRight: UInt8 = 0x19
    static let uturnRight: UInt8 = 0x1A     // up, round to the right, back down
    static let merge: UInt8 = 0x1B
    static let forkLeft: UInt8 = 0x1D
    static let forkRight: UInt8 = 0x1E
    static let rampRight: UInt8 = 0x27
    static let rampLeft: UInt8 = 0x28
    static let arrive: UInt8 = 0x3C         // destination pin
    static let uturnLeft: UInt8 = 0x3D
    static let ferry: UInt8 = 0x3E

    /// Roundabouts come in two sets: clockwise (left-hand traffic, e.g.
    /// Nepal, India, UK) with exits 1–9 at 0x0B–0x13 and 10–19 at
    /// 0x46–0x4F, and anticlockwise with 1–9 at 0x32–0x3A and 10–19 at
    /// 0x50–0x59. 0x0A / 0x31 are the roundabout without a number.
    static func roundabout(exit: Int?, leftHandTraffic: Bool) -> UInt8 {
        let plain: Int = leftHandTraffic ? 0x0A : 0x31
        let tens: Int = leftHandTraffic ? 0x3C : 0x46
        guard let exit else { return UInt8(plain) }
        if exit >= 1 && exit <= 9 { return UInt8(plain + exit) }
        if exit >= 10 && exit <= 19 { return UInt8(tens + exit) }
        return UInt8(plain)
    }

    static func code(for maneuver: Maneuver, instruction: String, arrived: Bool = false,
                     leftHandTraffic: Bool = AppSettings.leftHandTraffic) -> UInt8 {
        if arrived { return arrive }
        switch maneuver {
        case .straight, .depart: return straight
        case .left: return left
        case .right: return right
        case .slightLeft: return slightLeft
        case .slightRight: return slightRight
        case .sharpLeft: return sharpLeft
        case .sharpRight: return sharpRight
        case .uturnLeft: return uturnLeft
        case .uturnRight: return uturnRight
        case .rampLeft: return rampLeft
        case .rampRight: return rampRight
        case .forkLeft: return forkLeft
        case .forkRight: return forkRight
        case .merge: return merge
        case .roundaboutLeft, .roundaboutRight:
            return roundabout(exit: exitNumber(in: instruction), leftHandTraffic: leftHandTraffic)
        case .arrive: return arrive
        case .ferry: return ferry
        }
    }

    /// "take the 2nd exit" / "take the third exit" → 2 / 3.
    static func exitNumber(in text: String) -> Int? {
        let lower = text.lowercased()
        guard let range = lower.range(of: " exit") else { return nil }
        let before = lower[..<range.lowerBound]
        guard let word = before.split(separator: " ").last else { return nil }
        let digits = word.prefix { $0.isNumber }
        if let n = Int(digits), n > 0 { return n }
        let words = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"]
        if let i = words.firstIndex(of: String(word)) { return i + 1 }
        return nil
    }

    /// Shown one by one by "Check chosen icons", with the name on the dash.
    static func checkList(leftHandTraffic: Bool) -> [(name: String, code: UInt8)] {
        [
            ("Turn left", left), ("Turn right", right),
            ("Slight left", slightLeft), ("Slight right", slightRight),
            ("Sharp left", sharpLeft), ("Sharp right", sharpRight),
            ("U-turn right", uturnRight), ("U-turn left", uturnLeft),
            ("Keep left (fork)", forkLeft), ("Keep right (fork)", forkRight),
            ("Exit left (ramp)", rampLeft), ("Exit right (ramp)", rampRight),
            ("Merge", merge), ("Straight on", straight),
            ("Roundabout, 2nd exit", roundabout(exit: 2, leftHandTraffic: leftHandTraffic)),
            ("Destination", arrive),
        ]
    }
}
