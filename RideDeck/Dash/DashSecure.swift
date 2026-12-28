import Foundation
import CommonCrypto

/// Research (2026-12-28): the dash sends "vehicle-secure" segments of type
/// 0x0F (better-dash: AES-256-CBC under the session key we send at pairing,
/// first 16 bytes = IV). The hope is that one of them carries the odometer.
/// This only READS: it tries a few likely layouts and writes the results to
/// the connection log, so a log from a ride can be studied. Nothing is sent.
enum DashSecure {
    /// Every attempt, as log lines.
    static func attempts(segment seg: DashSegment, key: [UInt8]) -> [String] {
        let p = seg.payload
        let name = K1G.hex2(Int(seg.type)) + "." + K1G.hex2(Int(seg.sub))
        var lines: [String] = []
        func add(_ label: String, _ bytes: [UInt8]?) {
            guard let bytes else {
                lines.append("Secure \(name) \(label): no result")
                return
            }
            lines.append("Secure \(name) \(label): \(K1G.hex(bytes)) \(readable(bytes))")
        }
        // 1. better-dash layout: IV (16) ‖ ciphertext, PKCS7 padding.
        if p.count >= 32, (p.count - 16) % 16 == 0 {
            add("CBC iv+ct pkcs7", aes(op: kCCDecrypt, key: key, iv: Array(p[0..<16]), data: Array(p[16...]), padding: true))
            add("CBC iv+ct raw", aes(op: kCCDecrypt, key: key, iv: Array(p[0..<16]), data: Array(p[16...]), padding: false))
        }
        // 2. Whole payload with a zero IV (and as independent ECB blocks).
        if p.count >= 16, p.count % 16 == 0 {
            add("CBC zero-iv raw", aes(op: kCCDecrypt, key: key, iv: [UInt8](repeating: 0, count: 16), data: p, padding: false))
            add("ECB raw", aes(op: kCCDecrypt, key: key, iv: nil, data: p, padding: false))
        }
        // 3. Only the last block (the 0F 0B seen so far is 20 zero bytes + 12).
        if p.count >= 16 {
            add("last block ECB", aes(op: kCCDecrypt, key: key, iv: nil, data: Array(p.suffix(16)), padding: false))
        }
        return lines
    }

    /// AES-256 (key 32 bytes) decrypt/encrypt; CBC when `iv` is given, else ECB.
    static func aes(op: Int, key: [UInt8], iv: [UInt8]?, data: [UInt8], padding: Bool) -> [UInt8]? {
        guard key.count == kCCKeySizeAES256, !data.isEmpty else { return nil }
        var options = CCOptions(0)
        if padding { options |= CCOptions(kCCOptionPKCS7Padding) }
        if iv == nil { options |= CCOptions(kCCOptionECBMode) }
        var out = [UInt8](repeating: 0, count: data.count + kCCBlockSizeAES128)
        var moved = 0
        let outCount = out.count
        let status: CCCryptorStatus = key.withUnsafeBytes { k in
            data.withUnsafeBytes { d in
                out.withUnsafeMutableBytes { o in
                    if let iv {
                        return iv.withUnsafeBytes { v in
                            CCCrypt(CCOperation(op), CCAlgorithm(kCCAlgorithmAES), options,
                                    k.baseAddress, key.count, v.baseAddress,
                                    d.baseAddress, data.count, o.baseAddress, outCount, &moved)
                        }
                    }
                    return CCCrypt(CCOperation(op), CCAlgorithm(kCCAlgorithmAES), options,
                                   k.baseAddress, key.count, nil,
                                   d.baseAddress, data.count, o.baseAddress, outCount, &moved)
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return Array(out.prefix(moved))
    }

    /// Printable characters in quotes, plus any 2-, 3- and 4-byte big-endian
    /// numbers between 1,000 and 999,999 (a possible odometer in km or ×10).
    static func readable(_ bytes: [UInt8]) -> String {
        let ascii = String(bytes.map { (0x20...0x7E).contains($0) ? Character(UnicodeScalar($0)) : "." })
        var numbers: [String] = []
        if bytes.count >= 3 {
            for i in 0...(bytes.count - 3) {
                let v3: Int = (Int(bytes[i]) << 16) | (Int(bytes[i + 1]) << 8) | Int(bytes[i + 2])
                if (1_000...999_999).contains(v3) { numbers.append("@\(i):\(v3)") }
            }
        }
        let shown = numbers.prefix(6).joined(separator: " ")
        return "\"\(ascii)\"" + (shown.isEmpty ? "" : " nums " + shown)
    }
}
