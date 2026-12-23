import Foundation
import Security

// Swift port of the Tripper dash protocol from the open-source
// better-dash project (github.com/OpenMotoDash/better-dash, Apache-2.0).
// Packet names (q3c.*) follow that project so its notes stay useful.

enum DashButton: UInt8 {
    case right = 0x13
    case left = 0x14
    case down = 0x15
    case click = 0x18
}

/// How the turn bubble is sent distances of 1 km and more. Plain metres
/// stop at "999m"; which km form the dash takes is checked with the
/// distance format test (Dash → Troubleshooting).
enum BubbleKmFormat: String, CaseIterable, Identifiable {
    case km           // A: 0.1 km steps, unit matched in nav packet + route card
    case kmDecimal    // B: as A, with the dash's decimal flag (060D) on
    case metresDecimal // C: metres, decimal flag on (the dash may format "1700" itself)
    case metres       // D: plain metres (shows "999m" above 999)

    var id: String { rawValue }
    var usesKm: Bool { self == .km || self == .kmDecimal }
    var decimalFlag: Bool { self == .kmDecimal || self == .metresDecimal }
    var letter: String {
        switch self {
        case .km: return "A"
        case .kmDecimal: return "B"
        case .metresDecimal: return "C"
        case .metres: return "D"
        }
    }
    var title: String {
        switch self {
        case .km: return "A – km, units matched"
        case .kmDecimal: return "B – km + decimal flag"
        case .metresDecimal: return "C – metres + decimal flag"
        case .metres: return "D – metres only (999 m max)"
        }
    }
}

/// What the 1 Hz nav packet and the route card carry.
struct DashNav {
    var maneuver: UInt8 = K1G.maneuverStraight
    var toTurn: Double = 0
    var remaining: Double = 0
    var remainingSeconds: Double = 0
    var kmFormat: BubbleKmFormat = .metres
}

struct DashSegment {
    var type: UInt8
    var sub: UInt8
    var payload: [UInt8]
    var hex: String          // full segment, uppercase, like the Python code
}

enum K1G {
    static let magic: [UInt8] = [0x4B, 0x31, 0x47, 0x20]   // "K1G "

    // Fixed command packets
    static let requestAuth = "0016000200000000020100054B314720000804000101"       // q3c.e
    static let authPrefix = "0095000200000000020100054B3147200008000080"          // q3c.d
    static let navContext = "0016000200000000020100054B31472000052E00011E"        // q3c.q
    static let emptyLists = "002A000600000000020100054B31472000052F0001000530000100053100010005320001000533000100" // q3c.r
    static let startNav = "0016000200000000020100054B31472000068000010B"          // q3c.z2
    static let projectionFrame = "0016000200000000020100054B314720000556000155"   // q3c.g
    static let projectionStop = "0016000200000000020100054B3147200005560001AA"    // q3c.h
    static let projectionOff = "0016000200000000020100054B3147200006050001AA"     // q3c.x
    static let frameDecodedAck = "0016000200000000020100054B314720000611000155"   // q3c.L2
    static let ackK2 = "0016000200000000020100054B314720000612000155"
    static let ackR2 = "0016000200000000020100054B314720000680000105"
    static let ackT2 = "0016000200000000020100054B31472000068000010A"
    static let ackU2 = "0016000200000000020100054B314720000680000106"
    static let ackV2 = "0016000200000000020100054B314720000680000107"
    static let ackS2 = "0016000200000000020100054B314720000680000109"
    static let ackJ2 = "0016000200000000020100054B314720000680000122"

    /// One packet of the connect burst.
    enum BurstItem {
        case hex(String)
        case hostname      // hostname announce
        case phoneTime     // `06 06` with the phone's time (see `phoneTimePacket`)
    }

    /// better-dash also sends "…080a020008aa55000000000000" here. That `0A 02`
    /// packet sets the dash clock, and with its zero bytes it reset the bike's
    /// clock to 00:00 on every connect (seen on the bike 2026-12-18), so
    /// RideDeck leaves it out.
    /// better-dash's third packet was "…02060600030e3334": `06 06` = hour,
    /// minute, second of the capture (14:51:52). The dash took it as its
    /// clock – that is why it showed 02:51–02:55 after every connect
    /// (2026-12-23: right before connecting, wrong after). We send the
    /// phone's time there instead.
    static let initialBurst: [BurstItem] = [
        .hex("0016000200000000020100054b314720000804000101"),
        .hostname,
        .phoneTime,
        .hex("0016000200000000020100054b314720030557000155"),
        .hex("0016000200000000020100054b3147200405560001aa"),
        .hex("0016000200000000020100054b3147200506050001aa"),
        .hex("0016000200000000020100054b3147200605170001aa"),
        .hex("0044000a00000000020100054b3147200906080001ff060300015506040001a2060f0001aa0601000101054c000113052d00020000051b0001190521000132054d000132"),
    ]

    static let routeCardPrefix = "007E001100000000020100054B314720"
    static let routeCardSuffix = "050200013C050300013405050002000A050600013005070001300508000430333033055400013005090002004F0546000110050A000155050C000104050B0006303031303030055500012006050001AA060D0001AA"

    static let navUnitKmTenths = 10
    static let navUnitMeters = 30
    /// 0x0B is the roundabout "exit 1" icon (icon test video, 2026-12-22);
    /// the only code known before. Real turns use `DashManeuverCode`.
    static let maneuverContinue: UInt8 = 0x0B
    /// Plain "straight ahead" arrow.
    static let maneuverStraight: UInt8 = 0x09
    static let callTail = "0521000132054D000132"

    // MARK: Hex helpers

    static func bytes(_ hex: String) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(hex.count / 2)
        var chars = Array(hex.utf8)
        if chars.count % 2 == 1 { chars.insert(UInt8(ascii: "0"), at: 0) }
        var i = 0
        while i + 1 < chars.count {
            let s = String(decoding: chars[i...(i + 1)], as: UTF8.self)
            out.append(UInt8(s, radix: 16) ?? 0)
            i += 2
        }
        return out
    }

    static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined()
    }

    static func hex2(_ value: Int) -> String { String(format: "%02X", value & 0xFF) }
    static func hex4(_ value: Int) -> String { String(format: "%04X", value & 0xFFFF) }

    static func setLength(_ b: inout [UInt8]) {
        guard b.count >= 2 else { return }
        b[0] = UInt8((b.count >> 8) & 0xFF)
        b[1] = UInt8(b.count & 0xFF)
    }

    static func magicIndex(_ b: [UInt8]) -> Int? {
        guard b.count >= 4 else { return nil }
        for i in 0...(b.count - 4) where b[i] == 0x4B && b[i + 1] == 0x31 && b[i + 2] == 0x47 && b[i + 3] == 0x20 {
            return i
        }
        return nil
    }

    /// Writes the rolling sequence number right after "K1G " and fixes the length.
    static func patchSeq(_ pkt: [UInt8], seq: UInt8) -> [UInt8] {
        var b = pkt
        if let k = magicIndex(b), k + 4 < b.count { b[k + 4] = seq }
        setLength(&b)
        return b
    }

    // MARK: Packet builders

    /// `06 06` = the phone's local time of day: hour (0–23), minute,
    /// second, one byte each. better-dash's capture carried 0E 33 34
    /// (14:51:52), which the dash showed as 02:51 and kept running from.
    static func phoneTimePacket(_ date: Date, calendar: Calendar = .current) -> [UInt8] {
        let c = calendar.dateComponents([.hour, .minute, .second], from: date)
        let h = UInt8(max(0, min(23, c.hour ?? 0)))
        let m = UInt8(max(0, min(59, c.minute ?? 0)))
        let sec = UInt8(max(0, min(59, c.second ?? 0)))
        var b = bytes("0018000200000000020100054B314720")
        b.append(0x00)                                  // seq (patched on send)
        b += [0x06, 0x06, 0x00, 0x03, h, m, sec]
        setLength(&b)
        return b
    }

    /// Dash clock layouts to try with `clockPacket`. The `0A 02` packet
    /// sets the dash clock (better-dash's all-zero one set it to 00:00), but
    /// how a real time is written is unknown: "AA 55" then six bytes,
    /// guessed as hour, minute, second, day, month, year (2 digits).
    enum ClockLayout: String, CaseIterable, Identifiable {
        case binary, bcd
        var id: String { rawValue }
        var title: String { self == .binary ? "Layout 1 (plain numbers)" : "Layout 2 (BCD)" }
    }

    /// `0A 02` with the given local time. Only sent when the rider taps a
    /// clock test button (never on connect).
    static func clockPacket(_ date: Date, layout: ClockLayout, calendar: Calendar = .current) -> [UInt8] {
        let c = calendar.dateComponents([.hour, .minute, .second, .day, .month, .year], from: date)
        let fields: [Int] = [c.hour ?? 0, c.minute ?? 0, c.second ?? 0, c.day ?? 1, c.month ?? 1, (c.year ?? 2000) % 100]
        let encoded: [UInt8] = fields.map { clockByte($0, layout: layout) }
        var b = bytes("001D000200000000020100054B314720")
        b.append(0x00)                                  // seq (patched on send)
        b += [0x0A, 0x02, 0x00, 0x08, 0xAA, 0x55]
        b += encoded
        setLength(&b)
        return b
    }

    private static func clockByte(_ value: Int, layout: ClockLayout) -> UInt8 {
        let v = max(0, min(99, value))
        if layout == .bcd { return UInt8((v / 10) << 4 | (v % 10)) }
        return UInt8(v)
    }


    static func hostnameAnnounce(_ name: String) -> [UInt8] {
        let raw = Array(name.utf8.prefix(200))
        var b = bytes("0021000200000000020100054b314720")
        b += [0x01, 0x06, 0x0B, 0x00, UInt8(raw.count + 1)]
        b += raw
        b.append(0x00)
        setLength(&b)
        return b
    }

    /// The route card the dash shows in its gold bar (title + distance) and
    /// turn bubble. The suffix comes from better-dash's capture and carries
    /// a fixed turn code (0x3C) and a fixed total of 7.9 km: pass `maneuver`
    /// and `totalMeters` to put the live values in instead, otherwise the
    /// card (resent every second) fights the 1 Hz nav packet – the dash
    /// then shows "7.9 km" for ever and its turn bubble flickers.
    ///
    /// It also carries the arrival time (0508, "HHMM") and remaining time
    /// (050B, "HHMMSS"). We once thought the dash clock was their
    /// difference (captured 03:03 − 00:10:00 = 02:53), but with live values
    /// the bike still showed 02:52→02:53 at 9:00 (2026-12-23), so the clock
    /// comes from elsewhere. Live values are still sent: they are correct.
    static func routeCard(title: String, projectionOn: Bool,
                          maneuver: UInt8? = nil, totalMeters: Double? = nil,
                          primaryMeters: Double? = nil, kmFormat: BubbleKmFormat = .metres,
                          now: Date? = nil, remainingSeconds: Double = 0,
                          calendar: Calendar = .current) -> [UInt8] {
        let rt = Array(title.utf8.prefix(60)) + [0x00]
        var b = bytes(routeCardPrefix)
        b.append(0x00)                              // seq (patched on send)
        b += [0x05, 0x01, UInt8((rt.count >> 8) & 0xFF), UInt8(rt.count & 0xFF)]
        b += rt
        var suffix = bytes(routeCardSuffix)
        if let now {
            let (eta, left) = clockFields(now: now, remainingSeconds: remainingSeconds, calendar: calendar)
            setTLV(&suffix, tag: 0x0508, value: Array(eta.utf8))
            setTLV(&suffix, tag: 0x050B, value: Array(left.utf8))
        }
        if let maneuver { setTLV(&suffix, tag: 0x0502, value: [maneuver]) }
        // The card has its own next-turn unit (0506) and decimal flag
        // (060D). They must match the nav packet: the captured "metres"
        // unit, resent every second, turned 1.7 km (17 × 0.1 km) into "17 m".
        if let primaryMeters {
            let (_, pUnit) = primaryDistanceFields(primaryMeters, format: kmFormat)
            setTLV(&suffix, tag: 0x0506, value: bytes(unitByte(pUnit)))
            setTLV(&suffix, tag: 0x060D, value: [kmFormat.decimalFlag ? 0x55 : 0xAA])
        }
        if let totalMeters {
            let (tVal, tUnit) = distanceFields(totalMeters)
            setTLV(&suffix, tag: 0x0509, value: [UInt8((tVal >> 8) & 0xFF), UInt8(tVal & 0xFF)])
            setTLV(&suffix, tag: 0x0546, value: bytes(unitByte(tUnit)))
        }
        b += suffix
        // projection flag: byte after the LAST 06 05 00 01
        if b.count >= 5 {
            var i = b.count - 5
            while i >= 0 {
                if b[i] == 0x06 && b[i + 1] == 0x05 && b[i + 2] == 0x00 && b[i + 3] == 0x01 {
                    b[i + 4] = projectionOn ? 0x55 : 0xAA
                    break
                }
                i -= 1
            }
        }
        setLength(&b)
        return b
    }

    /// Replaces the value of a tag-length-value field (same length only) in a
    /// list of TLVs that starts at index 0. Leaves the bytes alone if the tag
    /// isn't there or the length differs.
    static func setTLV(_ tlvs: inout [UInt8], tag: Int, value: [UInt8]) {
        var i = 0
        while i + 4 <= tlvs.count {
            let t = Int(tlvs[i]) << 8 | Int(tlvs[i + 1])
            let len = Int(tlvs[i + 2]) << 8 | Int(tlvs[i + 3])
            let start = i + 4
            guard start + len <= tlvs.count else { return }
            if t == tag {
                if len == value.count { tlvs.replaceSubrange(start..<(start + len), with: value) }
                return
            }
            i = start + len
        }
    }

    /// Arrival time "HHMM" (24 h, local) and remaining time "HHMMSS", both
    /// in whole minutes so that arrival − remaining is exactly the current
    /// hour and minute (the dash shows that difference as its clock).
    static func clockFields(now: Date, remainingSeconds: Double, calendar: Calendar) -> (String, String) {
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let nowMinutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        let seconds = remainingSeconds.isFinite ? max(0, remainingSeconds) : 0
        let left: Int = min(99 * 60 + 59, Int((seconds / 60).rounded()))
        let eta: Int = (nowMinutes + left) % (24 * 60)
        let etaText = String(format: "%02d%02d", eta / 60, eta % 60)
        let leftText = String(format: "%02d%02d00", left / 60, left % 60)
        return (etaText, leftText)
    }

    /// The unit is appended as decimal digits in the stock app, so 30 → byte 0x30.
    private static func unitByte(_ unit: Int) -> String {
        String(unit)
    }

    /// Splits metres into the (value, unit) pair the dash expects.
    static func distanceFields(_ meters: Double) -> (Int, Int) {
        if meters < 1000 { return (Int(max(0, meters).rounded()), navUnitMeters) }
        return (min(65_535, Int((meters / 100).rounded())), navUnitKmTenths)
    }

    /// Next-turn distance for the turn bubble. In plain metres the bubble
    /// stops at "999m" (2026-12-22). The km formats send 0.1 km steps from
    /// 1 km up; the route card must then carry the same unit (see routeCard).
    static func primaryDistanceFields(_ meters: Double, format: BubbleKmFormat = .metres) -> (Int, Int) {
        if format.usesKm && meters >= 1000 { return distanceFields(meters) }
        return (min(65_535, Int(max(0, meters).rounded())), navUnitMeters)
    }

    static func activeNav(maneuver: UInt8, primaryMeters: Double, totalMeters: Double,
                          projectionOn: Bool = true, kmFormat: BubbleKmFormat = .metres) -> [UInt8] {
        let (pVal, pUnit) = primaryDistanceFields(primaryMeters, format: kmFormat)
        let (tVal, tUnit) = distanceFields(totalMeters)
        let tlvs = [
            "05020001" + hex2(Int(maneuver)),
            "05040002" + hex4(pVal),
            "05060001" + unitByte(pUnit),
            "05090002" + hex4(tVal),
            "05460001" + unitByte(tUnit),
            "050A0001" + "55",                          // decimal separator "."
            "06050001" + (projectionOn ? "55" : "AA"),
            "060D0001" + (kmFormat.decimalFlag ? "55" : "AA"),   // decimal formatting
        ]
        let inner = hex4(tlvs.count + 1) + "00000000020100054B31472000" + tlvs.joined()
        var b = bytes("0000" + inner)
        setLength(&b)
        return b
    }

    private static func musicTLV(_ ratio: Double) -> String {
        if ratio <= 0 { return "054C000110" }
        let idx = min(9, max(0, Int(ratio * 10)))
        return "054C0001" + hex2(0x11 + idx)
    }

    private static func alarmTLV(_ ratio: Double) -> String {
        if ratio <= 0 { return "051B000110" }
        let idx = min(9, max(0, Int(ratio * 10)))
        return "051B0001" + hex2(0x11 + idx)
    }

    /// 1 Hz status heartbeat (REForeGroundService.d)
    static func heartbeat(tempC: Int = 1, cellSignal: Int = 255, batteryPercent: Int,
                          gpsOn: Bool = true, charging: Bool = false, navDistance: Int = 0) -> [UInt8] {
        let inner = "0044000A00000000020100054B31472000"
            + "06080001" + hex2(cellSignal)
            + "06100001" + hex2(tempC + 40)
            + "06030001" + (gpsOn ? "55" : "AA")
            + "06040001" + hex2(batteryPercent + 100)
            + "060F0001" + (charging ? "55" : "AA")
            + musicTLV(0.6)
            + "052D0002" + hex4(navDistance)
            + alarmTLV(0.5)
            + callTail
        var b = bytes(inner)
        setLength(&b)
        return b
    }

    /// 1 Hz metadata packet (REForeGroundService.e)
    static func metadata(cellSignal: Int = 255, navDistance: Int = 0) -> [UInt8] {
        let inner = "0030000600000000020100054B31472000"
            + "06080001" + hex2(cellSignal)
            + musicTLV(0.6)
            + "052D0002" + hex4(navDistance)
            + alarmTLV(0.5)
            + callTail
        var b = bytes(inner)
        setLength(&b)
        return b
    }

    static func buttonAck(_ button: UInt8) -> [UInt8] {
        bytes("0016000200000000020100054B3147200006800001" + hex2(Int(button)))
    }

    static func sessionKeyPacket(ciphertext: [UInt8]) -> [UInt8] {
        bytes(authPrefix) + ciphertext
    }

    // MARK: Parsing dash → phone packets

    static func segments(_ data: [UInt8]) -> [DashSegment] {
        guard data.count >= 8 else { return [] }
        let count = Int(data[2]) << 8 | Int(data[3])
        var off = 8
        var out: [DashSegment] = []
        for _ in 0..<count {
            guard off + 4 <= data.count else { break }
            let t = data[off], s = data[off + 1]
            let len = Int(data[off + 2]) << 8 | Int(data[off + 3])
            off += 4
            let end = min(data.count, off + len)
            let payload = Array(data[off..<end])
            off = end
            out.append(DashSegment(type: t, sub: s, payload: payload,
                                   hex: hex([t, s, UInt8((len >> 8) & 0xFF), UInt8(len & 0xFF)] + payload)))
        }
        return out
    }

    // MARK: RSA session key

    /// RSA/PKCS#1 v1.5 encrypt (ssid ‖ aesKey) with the dash's public key.
    static func encryptSessionKey(ssid: String, modulusHex: String, exponentHex: String,
                                  aesKey: [UInt8]) throws -> [UInt8] {
        var modulus = bytes(modulusHex)
        while modulus.count > 1 && modulus[0] == 0 { modulus.removeFirst() }
        let exponent = bytes(exponentHex)

        func derLength(_ n: Int) -> [UInt8] {
            if n < 128 { return [UInt8(n)] }
            var lenBytes: [UInt8] = []
            var v = n
            while v > 0 { lenBytes.insert(UInt8(v & 0xFF), at: 0); v >>= 8 }
            return [0x80 | UInt8(lenBytes.count)] + lenBytes
        }
        func derInteger(_ raw: [UInt8]) -> [UInt8] {
            var b = raw
            while b.count > 1 && b[0] == 0 { b.removeFirst() }
            if let first = b.first, first & 0x80 != 0 { b.insert(0, at: 0) }
            return [0x02] + derLength(b.count) + b
        }
        let body = derInteger(modulus) + derInteger(exponent)
        let der = [0x30] + derLength(body.count) + body

        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: modulus.count * 8,
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(Data(der) as CFData, attrs as CFDictionary, &error) else {
            throw error?.takeRetainedValue() ?? NSError(domain: "RSA", code: 1)
        }
        let payload = Data(Array(ssid.utf8) + aesKey)
        guard let encrypted = SecKeyCreateEncryptedData(key, .rsaEncryptionPKCS1, payload as CFData, &error) else {
            throw error?.takeRetainedValue() ?? NSError(domain: "RSA", code: 2)
        }
        return [UInt8](encrypted as Data)
    }

    static func randomKey(_ count: Int = 32) -> [UInt8] {
        var key = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &key)
        return key
    }

    // MARK: Self-test against bytes produced by the original Python code

    static func selfTest() -> [String] {
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        func check(_ name: String, _ got: [UInt8], _ expected: String) -> String {
            hex(got) == expected ? "PASS \(name)" : "FAIL \(name)\n  got      \(hex(got))\n  expected \(expected)"
        }
        return [
            check("route card", routeCard(title: "Kathmandu", projectionOn: true),
                  "0074001100000000020100054B314720000501000A4B6174686D616E647500050200013C050300013405050002000A050600013005070001300508000430333033055400013005090002004F0546000110050A000155050C000104050B000630303130303005550001200605000155060D0001AA"),
            check("live route card", routeCard(title: "Kathmandu", projectionOn: true, maneuver: 0x0B, totalMeters: 5_600),
                  "0074001100000000020100054B314720000501000A4B6174686D616E647500050200010B050300013405050002000A05060001300507000130050800043033303305540001300509000200380546000110050A000155050C000104050B000630303130303005550001200605000155060D0001AA"),
            check("route card clock 18:20", routeCard(title: "Kathmandu", projectionOn: true, maneuver: 0x0B, totalMeters: 5_600,
                                                      now: Date(timeIntervalSince1970: 18 * 3600 + 20 * 60),
                                                      remainingSeconds: 754, calendar: utcCalendar),
                  "0074001100000000020100054B314720000501000A4B6174686D616E647500050200010B050300013405050002000A05060001300507000130050800043138333305540001300509000200380546000110050A000155050C000104050B000630303133303005550001200605000155060D0001AA"),
            check("route card km unit", routeCard(title: "Kathmandu", projectionOn: true, maneuver: 0x0B, totalMeters: 5_600,
                                                  primaryMeters: 1_700, kmFormat: .km),
                  "0074001100000000020100054B314720000501000A4B6174686D616E647500050200010B050300013405050002000A05060001100507000130050800043033303305540001300509000200380546000110050A000155050C000104050B000630303130303005550001200605000155060D0001AA"),
            check("clock 14:37 layout 1", clockPacket(Date(timeIntervalSince1970: 1_798_036_625), layout: .binary, calendar: utcCalendar),
                  "001D000200000000020100054B314720000A020008AA550E2505170C1A"),
            check("clock 14:37 layout 2", clockPacket(Date(timeIntervalSince1970: 1_798_036_625), layout: .bcd, calendar: utcCalendar),
                  "001D000200000000020100054B314720000A020008AA55143705231226"),
            check("phone time = capture 14:51:52", patchSeq(phoneTimePacket(Date(timeIntervalSince1970: 14 * 3600 + 51 * 60 + 52), calendar: utcCalendar), seq: 2),
                  "0018000200000000020100054B31472002060600030E3334"),
            check("hostname", hostnameAnnounce("iPhone"),
                  "001C000200000000020100054B31472001060B00076950686F6E6500"),
            check("nav info", activeNav(maneuver: 0x0B, primaryMeters: 350, totalMeters: 12_300),
                  "003B000900000000020100054B31472000050200010B05040002015E050600013005090002007B0546000110050A0001550605000155060D0001AA"),
            check("nav info 1.7 km", activeNav(maneuver: 0x0B, primaryMeters: 1_700, totalMeters: 12_300),
                  "003B000900000000020100054B31472000050200010B0504000206A4050600013005090002007B0546000110050A0001550605000155060D0001AA"),
            check("nav info 1.7 km (format A)", activeNav(maneuver: 0x0B, primaryMeters: 1_700, totalMeters: 12_300, kmFormat: .km),
                  "003B000900000000020100054B31472000050200010B050400020011050600011005090002007B0546000110050A0001550605000155060D0001AA"),
            check("heartbeat", heartbeat(batteryPercent: 80),
                  "0044000A00000000020100054B3147200006080001FF0610000129060300015506040001B4060F0001AA054C000117052D00020000051B0001160521000132054D000132"),
            check("metadata", metadata(),
                  "0030000600000000020100054B3147200006080001FF054C000117052D00020000051B0001160521000132054D000132"),
            check("sequence", patchSeq(bytes(projectionFrame), seq: 7),
                  "0016000200000000020100054B314720070556000155"),
        ]
    }
}
