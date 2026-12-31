import Foundation

/// Control channel to the Tripper dash (UDP 2000 out / 2002 in):
/// handshake, entering navigation mode, heartbeats and joystick events.
final class DashLink {
    enum State: String {
        case idle = "Not connected"
        case connecting = "Connecting…"
        case authenticating = "Pairing…"
        case connected = "Connected"
        case lost = "Dash not responding"
        case waiting = "Waiting for the dash…"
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
        /// Give up when the dash doesn't answer at all (used for automatic
        /// reconnects, so a switched-off bike doesn't count as "connected").
        var requireReply = false
    }

    /// Failure message when the dash never sent a single packet.
    static let noAnswer = "No answer from the dash"

    var onStateChange: ((State, String?) -> Void)?
    var onButton: ((DashButton) -> Void)?
    /// Fuel range in km as the dash shows it (RX `0C 07`, confirmed
    /// 2026-12-24: 0x2F = "47 km" on the dash). Called on the receive thread.
    var onFuelRange: ((Int) -> Void)?
    /// Provides the turn code, distances, time left and km format for the
    /// 1 Hz nav packet and the route card.
    var navProvider: (() -> DashNav)?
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
    // Gold bar test (see GoldBarTest). The last two are only used on `queue`.
    private var _goldBarTest = GoldBarTest.normal
    private var projectionPaused = false
    private var reopenGeneration = 0
    // Link health: the dash talks to us several times a second while it's on.
    private var lastReceive = Date.distantPast
    private var receivedAny = false
    private var lostReported = false
    // "Send failed" is logged once, then summed up every 10 s instead of per packet.
    private var failCount = 0
    private var lastFailErrno: Int32 = 0
    private var lastFailLog = Date.distantPast

    private var running: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _running }
        set { lock.lock(); _running = newValue; lock.unlock() }
    }

    var goldBarTest: GoldBarTest {
        get { lock.lock(); defer { lock.unlock() }; return _goldBarTest }
        set { lock.lock(); _goldBarTest = newValue; lock.unlock() }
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
        // iOS blocks broadcast for apps without the multicast entitlement
        // (free Apple ID), so "auto" starts direct; it lost ~20 s otherwise.
        self.useBroadcast = config.mode == "broadcast"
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
        if projectionStarted && !lostReported {
            sendHex(K1G.projectionStop)
            sendHex(K1G.projectionOff)
        }
        flushFailSummary()
        log.add("Dash link stopped")
        lock.lock()
        tx = nil
        lock.unlock()
        onStateChange?(.idle, nil)
    }

    /// Stops sending without the goodbye packets (the dash is gone anyway).
    private func stopTimersAndSocket() {
        running = false
        lock.lock()
        let activeTimers = timers
        timers.removeAll()
        tx = nil
        lock.unlock()
        activeTimers.forEach { $0.cancel() }
        flushFailSummary()
    }

    private var didReceive: Bool {
        lock.lock(); defer { lock.unlock() }
        return receivedAny
    }

    private func run() {
        guard !running else { return }
        running = true
        onStateChange?(.connecting, nil)
        // Automatic reconnects stay quiet until the dash answers (a parked bike can take many tries).
        if !config.requireReply {
            log.add("Connecting to dash \(config.dashIP) (mode: \(config.mode), SSID: '\(config.ssid)')")
            log.add(DashNetInfo.wifiSummary(dashIP: config.dashIP))
        }

        // Right after returning from another app (e.g. iPhone Settings → Wi-Fi)
        // or a quick second Connect, iOS can refuse the ports for a moment.
        var sockets: (UDPSocket, UDPSocket)?
        for attempt in 1...3 where running {
            if let rx = UDPSocket(port: listenPort, broadcast: true),
               let txS = UDPSocket(port: controlPort, broadcast: useBroadcast) {
                sockets = (rx, txS)
                break
            }
            let err = UDPSocket.lastError
            log.add("Could not open UDP ports 2000/2002 (\(err.step), errno \(err.code)) – try \(attempt) of 3")
            if attempt < 3 { Thread.sleep(forTimeInterval: 1) }
        }
        guard running else { return }
        guard let (rxSock, txSock) = sockets else {
            log.add("ERROR: could not open UDP ports 2000/2002")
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
        for item in K1G.initialBurst {
            switch item {
            case .hex(let packet):
                var b = K1G.bytes(packet)
                if b.count > 1 && b[0] == 0x00 && b[1] == 0x44, let i = find(b, [0x06, 0x10, 0x00, 0x01]), i + 4 < b.count {
                    b[i + 4] = 41   // 1 °C + 40, same as the heartbeat
                }
                send(b)
            case .hostname:
                send(K1G.hostnameAnnounce(config.hostname))
            case .phoneTime:
                let packet = K1G.phoneTimePacket(Date())
                send(packet)
                log.add("Sent phone time \(K1G.hex(Array(packet.suffix(3))))")
            }
            Thread.sleep(forTimeInterval: 0.02)
        }

        let gotAuth = authDone.wait(timeout: .now() + 8) == .success && authOK
        guard running else { return }
        if gotAuth {
            log.add("Authentication OK")
        } else if !didReceive {
            // Nothing at all from the dash (bike off, phone on another
            // network): don't pretend to be connected (seen in the office,
            // 2026-12-22). DashController keeps retrying quietly.
            if !config.requireReply {
                log.add("No answer from the dash in 8 s – is the bike on and the phone on its Wi-Fi? Retrying every 5 s.")
                log.add(DashNetInfo.wifiSummary(dashIP: config.dashIP))
            }
            stopTimersAndSocket()
            fail(Self.noAnswer)
            return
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

        let card = liveCard(projectionOn: false)
        for i in 0..<4 {
            send(card)
            if i < 3 { Thread.sleep(forTimeInterval: 0.35) }
        }
        log.add("Sent route card x4")

        sendHex(K1G.projectionFrame)
        projectionStarted = true
        startTimer(interval: 1.0 / Double(max(1, config.frameRate))) { [weak self] in
            guard let self, !self.projectionPaused else { return }
            self.sendHex(K1G.projectionFrame)
        }

        sendHex(K1G.startNav)
        log.add("Sent start-navigation (q3c.z2)")
        send(card)
        Thread.sleep(forTimeInterval: 0.45)

        sendNavInfo()
        startTimer(interval: 1.0) { [weak self] in self?.sendNavInfo() }
        send(liveCard(projectionOn: true))
        startTimer(interval: 1.0) { [weak self] in
            guard let self else { return }
            self.send(self.liveCard(projectionOn: !self.projectionPaused))
        }
    }

    // MARK: Gold bar test

    /// What the test does after a left/right press was handled.
    private func runGoldBarTest(_ test: GoldBarTest) {
        switch test {
        case .normal, .noAnswer:
            break
        case .startAgain:
            queue.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.running, self.projectionStarted else { return }
                self.sendHex(K1G.startNav)
            }
        case .reopen:
            queue.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.closeAndReopen() }
        }
    }

    /// The goodbye packets, a short pause, then the same start as on connect.
    /// On `queue`. Of several quick presses only the last one reopens.
    private func closeAndReopen() {
        guard running, projectionStarted else { return }
        reopenGeneration += 1
        let generation = reopenGeneration
        projectionPaused = true
        sendHex(K1G.projectionStop)
        sendHex(K1G.projectionOff)
        queue.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, generation == self.reopenGeneration else { return }
            self.projectionPaused = false
            guard self.running else { return }
            self.sendHex(K1G.navContext)
            self.sendHex(K1G.emptyLists)
            self.send(self.liveCard(projectionOn: false))
            self.sendHex(K1G.projectionFrame)
            self.sendHex(K1G.startNav)
            self.send(self.liveCard(projectionOn: true))
        }
    }

    private func currentNav() -> DashNav {
        navProvider?() ?? DashNav()
    }

    /// Route card with the same turn code, distances and units as the nav
    /// packet, so the two never disagree on the dash. It also carries the
    /// arrival and remaining time, from which the dash sets its clock.
    private func liveCard(projectionOn: Bool) -> [UInt8] {
        let nav = currentNav()
        return K1G.routeCard(title: config.routeTitle, projectionOn: projectionOn,
                             maneuver: nav.maneuver, totalMeters: nav.remaining,
                             primaryMeters: nav.toTurn, kmFormat: nav.kmFormat,
                             now: Date(), remainingSeconds: nav.remainingSeconds)
    }

    /// Sends the nav packet and route card now instead of waiting for the
    /// 1 Hz timer (turn icon test: the bubble changes with the code).
    func pushNavNow() {
        queue.async { [weak self] in
            guard let self, self.running, self.projectionStarted else { return }
            self.sendNavInfo()
            self.send(self.liveCard(projectionOn: !self.projectionPaused))
        }
    }

    /// Sends `06 06` (time of day) again now, e.g. after the phone's
    /// clock changed or to test without reconnecting.
    func sendPhoneTime() {
        queue.async { [weak self] in
            guard let self, self.running else { return }
            let packet = K1G.phoneTimePacket(Date())
            self.send(packet)
            self.log.add("Sent phone time \(K1G.hex(Array(packet.suffix(3)))) (button)")
        }
    }

    private func sendNavInfo() {
        let nav = currentNav()
        send(K1G.activeNav(maneuver: nav.maneuver, primaryMeters: nav.toTurn, totalMeters: nav.remaining,
                           kmFormat: nav.kmFormat))
    }

    private func tick() {
        send(K1G.heartbeat(batteryPercent: batteryPercent))
        send(K1G.metadata())
        checkLinkHealth()
    }

    /// The dash sends acks and status several times a second; 10 s of silence
    /// means it was switched off or the phone left its Wi-Fi.
    private func checkLinkHealth() {
        lock.lock()
        let silent = Date().timeIntervalSince(lastReceive)
        let heardBefore = receivedAny
        let already = lostReported
        if heardBefore && silent > 10 && !already { lostReported = true }
        lock.unlock()
        guard heardBefore, silent > 10, !already else { return }
        log.add(String(format: "Dash silent for %.0f s – bike off or out of Wi-Fi range. Stopping this connection.", silent))
        log.add(DashNetInfo.wifiSummary(dashIP: config.dashIP))
        stopTimersAndSocket()
        onStateChange?(.lost, "Dash not responding – bike off or Wi-Fi lost")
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
                noteSendFailure(err)
            }
        }
    }

    /// Called with `lock` held. Logs the first failure, then one line every 10 s.
    private func noteSendFailure(_ err: Int32) {
        if config.requireReply && !receivedAny { return }   // quiet reconnect attempt
        failCount += 1
        lastFailErrno = err
        let now = Date()
        if failCount == 1 && now.timeIntervalSince(lastFailLog) > 10 {
            log.add("Send failed errno \(err)\(Self.errnoHint(err))")
            lastFailLog = now
            failCount = 0
        } else if now.timeIntervalSince(lastFailLog) > 10 {
            log.add("Send failed \(failCount) times in the last 10 s (last errno \(err)\(Self.errnoHint(err)))")
            lastFailLog = now
            failCount = 0
        }
    }

    private func flushFailSummary() {
        lock.lock()
        let count = failCount
        let err = lastFailErrno
        failCount = 0
        lock.unlock()
        if count > 0 { log.add("Send failed \(count) more times (last errno \(err)\(Self.errnoHint(err)))") }
    }

    private static func errnoHint(_ err: Int32) -> String {
        switch err {
        case 51: return " – network unreachable"
        case 64: return " – dash is off"
        case 65: return " – no route to dash"
        case 9: return " – socket was closed"
        default: return ""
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
            lock.lock()
            lastReceive = Date()
            receivedAny = true
            lock.unlock()
            for seg in K1G.segments(data) {
                let key = K1G.hex2(Int(seg.type)) + "." + K1G.hex2(Int(seg.sub))
                counts[key, default: 0] += 1
                if seg.type == 0x0F {
                    // Secure segments in full (they were cut at 32 bytes).
                    log.add("RX from \(from): \(seg.hex)")
                } else if seg.type != 0x09 || counts[key, default: 0] <= 3 {
                    log.add("RX from \(from): \(String(seg.hex.prefix(64)))")
                }
                handle(seg)
            }
        }
    }

    private func handle(_ seg: DashSegment) {
        let hex = seg.hex
        if seg.type == 0x01 && seg.sub == 0x01 && hex.count == 16 && hex.hasPrefix("010100054B3147"),
           let value = UInt8(String(hex.suffix(2)), radix: 16) {
            noteDashCounter(value)
            return
        }
        // Read-only: the dash reports its fuel range; nothing is sent back.
        if hex.count == 12 && hex.hasPrefix("0C070002"), let km = Int(String(hex.suffix(4)), radix: 16) {
            onFuelRange?(km)
            return
        }
        if seg.type == 0x07 {
            handleAuth(seg)
            return
        }
        if seg.type == 0x0F {
            noteSecure(seg)
            return
        }
        if hex.hasPrefix("09060001") && hex.hasSuffix("55") {
            sendHex(K1G.frameDecodedAck)
            return
        }
        if hex.hasPrefix("09000001") && hex.count >= 10 {
            let byteHex = String(hex.dropFirst(8).prefix(2))
            if let value = UInt8(byteHex, radix: 16) {
                let button = DashButton(rawValue: value)
                // Anything but left/right is always answered as usual.
                let test: GoldBarTest = button == .left || button == .right ? goldBarTest : .normal
                if test != .noAnswer { send(K1G.buttonAck(value)) }
                if let button {
                    log.add("Joystick: \(button)" + (test == .normal ? "" : " (gold bar test: \(test.title))"))
                    onButton?(button)
                    runGoldBarTest(test)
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

    // MARK: Secure data (research, read-only)

    /// Each distinct 0x0F segment is tried with the session key once per
    /// link; the results go to the log. Nothing is sent back.
    private var secureSeen: Set<String> = []

    private func noteSecure(_ seg: DashSegment) {
        guard !secureSeen.contains(seg.hex), secureSeen.count < 40 else { return }
        secureSeen.insert(seg.hex)
        guard let key = aesKey else {
            log.add("Secure segment before the session key was sent – can't decode")
            return
        }
        for line in DashSecure.attempts(segment: seg, key: key) { log.add(line) }
    }

    // MARK: Dash restart detection

    /// The dash's 01.01 packet ends in a counter that goes up by one every
    /// second (8 bits, wraps every 256 s). A jump means the dash restarted
    /// (bike switched off and on, or a dash reboot). Shared across links so
    /// a restart between two connections shows up too.
    private static let counterLock = NSLock()
    private static var lastCounter: (value: UInt8, time: Date)?
    private var sawCounter = false

    private func noteDashCounter(_ value: UInt8) {
        let now = Date()
        Self.counterLock.lock()
        let previous = Self.lastCounter
        Self.lastCounter = (value, now)
        Self.counterLock.unlock()

        let firstInLink = !sawCounter
        sawCounter = true
        if firstInLink {
            log.add("Dash heartbeat counter \(value) (counts seconds since the dash started, wraps every 256 s)")
        }
        guard let previous else { return }
        let elapsed: Double = now.timeIntervalSince(previous.time)
        // After ~3 minutes the 8-bit counter may have wrapped: can't tell.
        guard elapsed >= 0 && elapsed < 180 else { return }
        let delta = Self.counterJump(previous: previous.value, now: value, elapsed: elapsed)
        if delta > 4 {
            log.add("Dash restarted: heartbeat counter \(value), expected about \(Self.expectedCounter(previous.value, elapsed)) – the bike was switched off and on, or the dash rebooted")
        }
    }

    private static func expectedCounter(_ previous: UInt8, _ elapsed: Double) -> Int {
        let steps: Int = Int(elapsed.rounded())
        return (Int(previous) + steps) & 0xFF
    }

    /// Distance between the counter seen and the one expected, on the 0–255 circle.
    private static func counterJump(previous: UInt8, now: UInt8, elapsed: Double) -> Int {
        let expected: Int = expectedCounter(previous, elapsed)
        let diff: Int = abs(Int(now) - expected)
        return min(diff, 256 - diff)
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
            // Research: lets a saved log decode the dash's secure 0x0F data.
            // A new random key every connection; it only matters for this link.
            log.add("Session key (for decoding dash data): \(K1G.hex(aesKey!))")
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
