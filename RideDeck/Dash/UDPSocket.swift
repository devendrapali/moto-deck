import Foundation
import Darwin
import Combine

/// Minimal BSD UDP socket, bound to the Wi-Fi interface so packets for the
/// dash never leak out over mobile data.
final class UDPSocket {
    let fd: Int32
    private static let ipBoundIf: Int32 = 25        // IP_BOUND_IF on Darwin
    private static let errLock = NSLock()
    private static var _lastError: (Int32, String) = (0, "")
    /// Why the last init failed: errno and the step ("socket", "bind").
    /// Read right after a failed init; `errno` itself gets overwritten by close().
    static var lastError: (code: Int32, step: String) {
        errLock.lock(); defer { errLock.unlock() }
        return _lastError
    }
    private static func setLastError(_ code: Int32, _ step: String) {
        errLock.lock(); _lastError = (code, step); errLock.unlock()
    }

    init?(port: UInt16, broadcast: Bool, receiveTimeoutMs: Int = 500) {
        fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else {
            UDPSocket.setLastError(errno, "socket")
            return nil
        }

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
            UDPSocket.setLastError(errno, "bind port \(port)")
            // No close() here: Swift runs deinit for a failed init once all
            // properties are set, and a second close could hit a reused fd.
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
///
/// Every connection also goes to its own dated file in Documents/DashLogs
/// ("Dash 2026-12-18 18-05.txt"), so the log of a ride can be shared later,
/// also from the Files app (On My iPhone → RideDeck → DashLogs).
final class DashLog: ObservableObject {
    static let shared = DashLog()

    @Published private(set) var lines: [String] = []
    private var buffer: [String] = []
    private var pendingFile: [String] = []
    private var sessionFile: URL?
    private let lock = NSLock()
    private var flushScheduled = false
    private let io = DispatchQueue(label: "dash.log.io")
    private let keepFiles = 40
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    static var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("DashLogs", isDirectory: true)
    }

    func add(_ message: String) {
        lock.lock()
        let line = "\(formatter.string(from: Date()))  \(message)"
        buffer.append(line)
        if buffer.count > 3000 { buffer.removeFirst(buffer.count - 3000) }
        if sessionFile != nil { pendingFile.append(line) }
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
        let toWrite = pendingFile
        let file = sessionFile
        pendingFile.removeAll()
        flushScheduled = false
        lock.unlock()
        lines = copy
        if let file, !toWrite.isEmpty { append(toWrite, to: file) }
    }

    private func append(_ newLines: [String], to file: URL) {
        let data = Data((newLines.joined(separator: "\n") + "\n").utf8)
        io.async {
            if let handle = try? FileHandle(forWritingTo: file) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: file, options: .atomic)
            }
        }
    }

    /// Starts a new dated log file (called on every connect). The on-screen
    /// log starts fresh too; earlier ones stay in the saved logs.
    func beginSession() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let name = DateFormatter()
        name.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let file = Self.folder.appendingPathComponent("Dash \(name.string(from: Date())).txt")
        let header = DateFormatter()
        header.dateFormat = "yyyy-MM-dd HH:mm:ss ZZZZ"
        let info = Bundle.main.infoDictionary ?? [:]
        let version = (info["CFBundleShortVersionString"] as? String) ?? "?"
        let title = "Moto Deck \(version) dash log – \(header.string(from: Date()))"
        lock.lock()
        let earlier = buffer       // e.g. a self-test run just before connecting
        buffer.removeAll()
        pendingFile = [title] + earlier
        sessionFile = file
        lock.unlock()
        flush()
        io.async { [keepFiles] in Self.prune(keep: keepFiles) }
    }

    func endSession() {
        flush()
        lock.lock()
        sessionFile = nil
        lock.unlock()
    }

    func clear() {
        lock.lock()
        buffer.removeAll()
        lock.unlock()
        flush()
    }

    /// The on-screen log as one text.
    var text: String {
        lock.lock(); defer { lock.unlock() }
        return buffer.joined(separator: "\n")
    }

    func exportFile() -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MotoDeck-dash-log.txt")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    /// Saved connection logs, newest first.
    static func savedLogs() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "txt" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private static func prune(keep: Int) {
        for old in savedLogs().dropFirst(keep) { try? FileManager.default.removeItem(at: old) }
    }
}
