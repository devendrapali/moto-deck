import Foundation
import Darwin
import Network

/// What the phone's Wi-Fi looks like, for the connection log. Reading the
/// network name needs an entitlement a free Apple ID doesn't get, so this
/// logs the phone's Wi-Fi address instead: on the dash network it is
/// 192.168.1.x; no address means the phone has left Wi-Fi altogether.
/// (Some home/shop routers also use 192.168.1.x, so a matching address is
/// a strong hint, not proof.)
enum DashNetInfo {
    /// e.g. "Wi-Fi address 192.168.1.3 (same network as the dash 192.168.1.1)".
    static func wifiSummary(dashIP: String) -> String {
        guard let (address, mask) = wifiAddress() else {
            return "Wi-Fi: phone has no Wi-Fi address (not on any Wi-Fi network)"
        }
        let same = sameSubnet(address, dashIP, mask: mask)
        return "Wi-Fi address \(address)" + (same ? " (same network as the dash \(dashIP))"
                                                  : " – NOT the dash network (\(dashIP))")
    }

    /// The IPv4 address and netmask of en0 (the Wi-Fi interface), if any.
    static func wifiAddress() -> (String, String)? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var result: (String, String)?
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let item = cursor {
            let entry = item.pointee
            cursor = entry.ifa_next
            guard String(cString: entry.ifa_name) == "en0",
                  let addr = entry.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let ip = Self.text(addr)
            let mask = entry.ifa_netmask.map { Self.text($0) } ?? "255.255.255.0"
            if !ip.isEmpty { result = (ip, mask) }
        }
        return result
    }

    private static func text(_ sa: UnsafeMutablePointer<sockaddr>) -> String {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let ok = getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
        return ok == 0 ? String(cString: host) : ""
    }

    private static func sameSubnet(_ a: String, _ b: String, mask: String) -> Bool {
        var x = in_addr(), y = in_addr(), m = in_addr()
        guard inet_pton(AF_INET, a, &x) == 1, inet_pton(AF_INET, b, &y) == 1,
              inet_pton(AF_INET, mask, &m) == 1 else { return false }
        return (x.s_addr & m.s_addr) == (y.s_addr & m.s_addr)
    }
}

/// Logs every change of the phone's Wi-Fi while a dash session runs, e.g.
/// "Wi-Fi changed: lost" when iOS drops the dash network mid-ride.
final class DashWiFiWatcher {
    private var monitor: NWPathMonitor?
    private let queue = DispatchQueue(label: "dash.wifi.watch")
    private var lastText = ""

    func start(dashIP: String, log: DashLog) {
        stop()
        lastText = ""
        let m = NWPathMonitor(requiredInterfaceType: .wifi)
        m.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let state = path.status == .satisfied ? "up" : "lost"
            let text = "Wi-Fi changed: \(state) – " + DashNetInfo.wifiSummary(dashIP: dashIP)
            // The first update only reports the starting state.
            if self.lastText.isEmpty {
                self.lastText = text
                return
            }
            guard text != self.lastText else { return }
            self.lastText = text
            log.add(text)
        }
        m.start(queue: queue)
        monitor = m
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
    }
}
