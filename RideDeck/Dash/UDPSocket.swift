import Foundation
import Darwin
import Combine

/// Minimal BSD UDP socket, bound to the Wi-Fi interface so packets for the
/// dash never leak out over mobile data.
final class UDPSocket {
    let fd: Int32
    private static let ipBoundIf: Int32 = 25        // IP_BOUND_IF on Darwin

    init?(port: UInt16, broadcast: Bool, receiveTimeoutMs: Int = 500) {
        fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }

        var yes: Int32 = 1
        let intSize = socklen_t(MemoryLayout<Int32>.size)
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, intSize)
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, intSize)
        if broadcast {
            setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, intSize)
        }
        var ifIndex = if_nametoindex("en0")
        if ifIndex != 0 {
            setsockopt(fd, IPPROTO_IP, UDPSocket.ipBoundIf, &ifIndex, socklen_t(MemoryLayout<UInt32>.size))
        }
        var sendBuf: Int32 = 1 << 19
        setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &sendBuf, intSize)
        var tv = timeval(tv_sec: receiveTimeoutMs / 1000, tv_usec: Int32((receiveTimeoutMs % 1000) * 1000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = in_addr_t(0)
        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result != 0 {
            Darwin.close(fd)
            return nil
        }
    }

    deinit { Darwin.close(fd) }

    /// Returns 0 on success or the errno value.
    @discardableResult
    func send(_ bytes: [UInt8], to ip: String, port: UInt16) -> Int32 {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, ip, &addr.sin_addr) == 1 else { return EINVAL }
        let sent = bytes.withUnsafeBytes { buf -> Int in
            withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, buf.baseAddress, buf.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        return sent == bytes.count ? 0 : errno
    }

    /// Blocks up to the receive timeout. Returns (data, sender IP) or nil.
    func receive() -> ([UInt8], String)? {
        var buffer = [UInt8](repeating: 0, count: 65_535)
        var from = sockaddr_in()
        var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let n = buffer.withUnsafeMutableBytes { buf -> Int in
            withUnsafeMutablePointer(to: &from) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, buf.baseAddress, buf.count, 0, $0, &fromLen)
                }
            }
        }
        guard n > 0 else { return nil }
        var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        var sinAddr = from.sin_addr
        inet_ntop(AF_INET, &sinAddr, &ipBuf, socklen_t(INET_ADDRSTRLEN))
        return (Array(buffer[0..<n]), String(cString: ipBuf))
    }
}

/// Thread-safe rolling log of the dash connection, shareable as a text file.
final class DashLog: ObservableObject {
    static let shared = DashLog()

    @Published private(set) var lines: [String] = []
    private var buffer: [String] = []
    private let lock = NSLock()
    private var flushScheduled = false
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    func add(_ message: String) {
        lock.lock()
        buffer.append("\(formatter.string(from: Date()))  \(message)")
        if buffer.count > 3000 { buffer.removeFirst(buffer.count - 3000) }
        let needsFlush = !flushScheduled
        flushScheduled = true
        lock.unlock()
        if needsFlush {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.flush() }
        }
    }

    private func flush() {
        lock.lock()
        let copy = buffer
        flushScheduled = false
        lock.unlock()
        lines = copy
    }

    func clear() {
        lock.lock()
        buffer.removeAll()
        lock.unlock()
        flush()
    }

    func exportFile() -> URL? {
        lock.lock()
        let text = buffer.joined(separator: "\n")
        lock.unlock()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("RideDeck-dash-log.txt")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}
