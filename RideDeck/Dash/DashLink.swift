import Foundation

/// Control channel to the Tripper dash (UDP 2000 out / 2002 in):
/// handshake, entering navigation mode, heartbeats and joystick events.
final class DashLink {
    enum State: String {
        case idle = "Not connected"
        case connecting = "Connecting…"
        case authenticating = "Pairing…"
        case connected = "Connected"
        case failed = "Failed"
    }

    struct Config {
        var ssid: String
        var dashIP: String
        var mode: String            // auto / broadcast / unicast
        var hostname: String
        var routeTitle: String
        var frameRate: Int
        var replyToCommands: Bool
    }

    var onStateChange: ((State, String?) -> Void)?
    var onButton: ((DashButton) -> Void)?
    /// Provides (maneuver, metres to turn, metres remaining) for the 1 Hz nav packet.
    var navProvider: (() -> (UInt8, Double, Double))?
    var batteryPercent: Int = 80

    private let config: Config
    private let log = DashLog.shared
    private let queue = DispatchQueue(label: "dash.control")
    private let lock = NSLock()
    private var tx: UDPSocket?
    private var rxThread: Thread?
    private var timers: [DispatchSourceTimer] = []
    private var seq: UInt8 = 0
    private var useBroadcast: Bool
    private var _running = false
    private var projectionStarted = false

    private var running: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _running }
        set { lock.lock(); _running = newValue; lock.unlock() }
    }

    // auth
    private var modulusHex: String?
    private var exponentHex: String?
    private var aesKey: [UInt8]?
    private var keySent = false
    private var retries = 0
    private let authDone = DispatchSemaphore(value: 0)
    private var authOK = false

    private let controlPort: UInt16 = 2000
    private let listenPort: UInt16 = 2002

    init(config: Config) {
        self.config = config
        self.useBroadcast = config.mode != "unicast"
    }

    private var destination: String {
        if useBroadcast {
            let parts = config.dashIP.split(separator: ".")
            if parts.count == 4 { return parts.prefix(3).joined(separator: ".") + ".255" }
            return "192.168.1.255"
        }
        return config.dashIP
    }

    // MARK: Lifecycle

    func start() {
        DispatchQueue.global(qos: .userInitiated).async { self.run() }
    }

    func stop() {
        guard running else { return }
        running = false
        lock.lock()
        let activeTimers = timers
        timers.removeAll()
        lock.unlock()
        activeTimers.forEach { $0.cancel() }
        if projectionStarted {
            sendHex(K1G.projectionStop)
            sendHex(K1G.projectionOff)
        }
        log.add("Dash link stopped")
        lock.lock()
        tx = nil
        lock.unlock()
        onStateChange?(.idle, nil)
    }

    private func run() {
        guard !running else { return }
        running = true
        onStateChange?(.connecting, nil)
        log.add("Connecting to dash \(config.dashIP) (mode: \(config.mode), SSID: '\(config.ssid)')")

        guard let rxSock = UDPSocket(port: listenPort, broadcast: true),
              let txSock = UDPSocket(port: controlPort, broadcast: useBroadcast) else {
            log.add("ERROR: could not open UDP ports 2000/2002 (errno \(errno))")
            fail("Couldn't open network ports. Is the phone on the dash Wi-Fi?")
            return
        }
        lock.lock()
        tx = txSock
        lock.unlock()

        // Listen BEFORE the burst – the dash answers within milliseconds.
        let thread = Thread { [weak self] in self?.receiveLoop(rxSock) }
        thread.name = "dash.rx"
        thread.start()
        rxThread = thread

        onStateChange?(.authenticating, nil)
        for packet in K1G.initialBurst {
            if let packet {
                var b = K1G.bytes(packet)
                if b.count > 1 && b[0] == 0x00 && b[1] == 0x44, let i = find(b, [0x06, 0x10, 0x00, 0x01]), i + 4 < b.count {
                    b[i + 4] = 41   // 1 °C + 40, same as the heartbeat
                }
                send(b)
            } else {
                send(K1G.hostnameAnnounce(config.hostname))
            }
            Thread.sleep(forTimeInterval: 0.02)
        }

        let gotAuth = authDone.wait(timeout: .now() + 8) == .success && authOK
        guard running else { return }
        if gotAuth {
            log.add("Authentication OK")
        } else {
            log.add("Auth timeout – check the SSID in Dash settings matches the dash Wi-Fi exactly, or restart the bike. Continuing anyway.")
        }

        enterNavigationMode()
        startTimer(interval: 1.0) { [weak self] in self?.tick() }
        onStateChange?(.connected, gotAuth ? nil : "Paired without confirmation – watch the dash")
    }

    private func fail(_ message: String) {
        running = false
        onStateChange?(.failed, message)
    }

    private func enterNavigationMode() {
        sendHex(K1G.navContext)
        sendHex(K1G.emptyLists)

        let card = K1G.routeCard(title: config.routeTitle, projectionOn: false)
        let cardOn = K1G.routeCard(title: config.routeTitle, projectionOn: true)
        for i in 0..<4 {
            send(card)
            if i < 3 { Thread.sleep(forTimeInterval: 0.35) }
        }
        log.add("Sent route card x4")

        sendHex(K1G.projectionFrame)
        projectionStarted = true
        startTimer(interval: 1.0 / Double(max(1, config.frameRate))) { [weak self] in
            self?.sendHex(K1G.projectionFrame)
        }

        sendHex(K1G.startNav)
        log.add("Sent start-navigation (q3c.z2)")
        send(card)
        Thread.sleep(forTimeInterval: 0.45)

        sendNavInfo()
        startTimer(interval: 1.0) { [weak self] in self?.sendNavInfo() }
        send(cardOn)
        startTimer(interval: 1.0) { [weak self] in self?.send(cardOn) }
    }

    private func sendNavInfo() {
        let (maneuver, toTurn, remaining) = navProvider?() ?? (K1G.maneuverContinue, 500, 500)
        send(K1G.activeNav(maneuver: maneuver, primaryMeters: toTurn, totalMeters: remaining))
    }

    private func tick() {
        send(K1G.heartbeat(batteryPercent: batteryPercent))
        send(K1G.metadata())
    }

    private func startTimer(interval: Double, _ block: @escaping () -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(20))
        timer.setEventHandler { [weak self] in
            guard let self, self.running else { return }
            block()
        }
        timer.resume()
        lock.lock()
        timers.append(timer)
        lock.unlock()
    }

    // MARK: Sending (thread-safe, one packet at a time like the stock app)

    private func sendHex(_ hex: String) { send(K1G.bytes(hex)) }

    private func send(_ packet: [UInt8]) {
        lock.lock()
        defer { lock.unlock() }
        guard let tx else { return }
        let b = K1G.patchSeq(packet, seq: seq)
        seq &+= 1
        let err = tx.send(b, to: destination, port: controlPort)
        if err != 0 {
            if useBroadcast && config.mode == "auto" {
                log.add("Broadcast blocked by iOS (errno \(err)) – switching to direct mode")
                useBroadcast = false
                tx.send(b, to: destination, port: controlPort)
            } else {
                log.add("Send failed errno \(err)")
            }
        }
    }

    // MARK: Receiving

    private func receiveLoop(_ rx: UDPSocket) {
        var lastSummary = Date()
        var counts: [String: Int] = [:]
        while running {
            guard let packet = rx.receive() else {
                if Date().timeIntervalSince(lastSummary) > 10 && !counts.isEmpty {
                    log.add("RX summary: " + counts.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: ", "))
                    counts.removeAll()
                    lastSummary = Date()
                }
                continue
            }
            let (data, from) = packet
            for seg in K1G.segments(data) {
                let key = K1G.hex2(Int(seg.type)) + "." + K1G.hex2(Int(seg.sub))
                counts[key, default: 0] += 1
                if seg.type != 0x09 || counts[key, default: 0] <= 3 {
                    log.add("RX from \(from): \(String(seg.hex.prefix(64)))")
                }
                handle(seg)
            }
        }
    }

    private func handle(_ seg: DashSegment) {
        let hex = seg.hex
        if seg.type == 0x07 {
            handleAuth(seg)
            return
        }
        if hex.hasPrefix("09060001") && hex.hasSuffix("55") {
            sendHex(K1G.frameDecodedAck)
            return
        }
        if hex.hasPrefix("09000001") && hex.count >= 10 {
            let byteHex = String(hex.dropFirst(8).prefix(2))
            if let value = UInt8(byteHex, radix: 16) {
                send(K1G.buttonAck(value))
                if let button = DashButton(rawValue: value) {
                    log.add("Joystick: \(button)")
                    onButton?(button)
                    return
                }
            }
        }
        guard config.replyToCommands else { return }
        if hex.hasPrefix("09040001") && hex.hasSuffix("55") { sendHex(K1G.ackK2); return }
        if hex.hasPrefix("090A0001") && hex.hasSuffix("55") { sendHex(K1G.ackT2); return }
        let replies: [(String, String)] = [
            ("0900000106", K1G.ackU2), ("0900000107", K1G.ackV2), ("0900000109", K1G.ackS2),
            ("0900000105", K1G.ackR2), ("090000010A", K1G.ackT2), ("0900000122", K1G.ackJ2),
        ]
        for (marker, reply) in replies where hex.contains(marker) {
            sendHex(reply)
            return
        }
    }

    private func handleAuth(_ seg: DashSegment) {
        let payloadHex = K1G.hex(seg.payload)
        switch seg.sub {
        case 0x00:
            modulusHex = payloadHex
            log.add("Dash public key received (\(seg.payload.count) bytes)")
        case 0x03:
            exponentHex = payloadHex
        case 0x01:
            if seg.payload.first == 0x01 {
                authOK = true
                authDone.signal()
            } else {
                retries += 1
                modulusHex = nil
                exponentHex = nil
                keySent = false
                log.add("Dash rejected pairing (status \(K1G.hex(Array(seg.payload.prefix(1))))) – retry \(retries)")
                if retries <= 5 { sendHex(K1G.requestAuth) } else { authDone.signal() }
            }
            return
        default:
            return
        }

        guard !keySent, let mod = modulusHex, let exp = exponentHex else { return }
        if aesKey == nil { aesKey = K1G.randomKey() }
        do {
            let ct = try K1G.encryptSessionKey(ssid: config.ssid, modulusHex: mod, exponentHex: exp, aesKey: aesKey!)
            guard ct.count == 128 else {
                log.add("Unexpected RSA size \(ct.count) bytes – this dash may use a different key")
                return
            }
            keySent = true
            send(K1G.sessionKeyPacket(ciphertext: ct))
            log.add("Sent session key")
        } catch {
            log.add("RSA error: \(error.localizedDescription)")
        }
    }

    private func find(_ hay: [UInt8], _ needle: [UInt8]) -> Int? {
        guard hay.count >= needle.count else { return nil }
        for i in 0...(hay.count - needle.count) where Array(hay[i..<(i + needle.count)]) == needle {
            return i
        }
        return nil
    }
}
