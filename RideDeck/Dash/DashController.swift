import UIKit
import CoreLocation
import VideoToolbox
import Security
import Combine

/// Runs the whole dash session: control link + 4 fps video stream.
final class DashController: ObservableObject {
    @Published private(set) var state: DashLink.State = .idle
    @Published private(set) var message: String?
    @Published private(set) var videoStatus = "Idle"
    @Published private(set) var framesSent = 0
    /// Starts on the screen the rider picked last (Map the first time).
    /// Picking one in the app or with the joystick is remembered.
    @Published var screen: DashScreen = AppSettings.dashScreen {
        didSet {
            // A pick (or navigation's map) ends a greeting that is still showing.
            mutate {
                $0.screen = screen
                $0.briefScreen = nil
            }
            if !switchingForNavigation && !Demo.isActive { AppSettings.dashScreen = screen }
        }
    }
    private var switchingForNavigation = false
    /// The screens the rider left switched on, in order (never empty).
    @Published private(set) var screens: [DashScreen] = AppSettings.dashScreensOn
    @Published var showGrid = false {
        didSet { mutate { $0.showGrid = showGrid } }
    }
    /// Turn-icon test: the maneuver code being sent instead of the real one.
    @Published private(set) var iconTestCode: Int?
    /// Test only, never saved: `normal` again after every app start.
    @Published var goldBarTest = GoldBarTest.normal {
        didSet {
            guard goldBarTest != oldValue else { return }
            link?.goldBarTest = goldBarTest
            log.add("Gold bar test: \(goldBarTest.title)")
        }
    }
    /// Set while "Check chosen icons" runs: what the current code should show.
    @Published private(set) var iconTestName: String?
    @Published private(set) var reconnecting = false
    /// Fuel range from the dash: the latest value, kept after disconnecting
    /// (with the time it was heard) so Home can show it between rides.
    @Published private(set) var fuelRange: FuelRange? = FuelRange.saved
    /// The picture "My images" is on (nil = no pictures).
    @Published private(set) var shownImage: ShownImage?

    struct ShownImage: Equatable {
        /// `DashImage.createdAt` of the picture.
        let id: Date
        let number: Int
        let count: Int
    }

    private var link: DashLink?
    private var encoder: DashVideoEncoder?     // only touched on videoQueue
    private var rtp: RTPSender?
    private let renderer = DashRenderer()
    private let videoQueue = DispatchQueue(label: "dash.video")
    private var frameTimer: DispatchSourceTimer?
    private var frameIndex: Int64 = 0
    private var fps = 4
    private var lastRestart = Date.distantPast

    private let lock = NSLock()
    private var frameData = DashFrameData()
    private var navValues = DashNav()
    private var images: [(id: Date, image: UIImage, caption: String)] = []
    private var imageIndex = 0

    // Automatic reconnect after the dash goes quiet (bike off, out of range).
    private var routeTitle = "Moto Deck"
    private var reconnectUntil: Date?
    private var reconnectAttempts = 0
    private var iconTestTimer: Timer?
    private var iconCheckIndex = 0
    /// Bumped by connect/disconnect, so a late Wi-Fi join answer is ignored.
    private var connectGeneration = 0
    private var joiningWiFi = false

    private var health = MapHealth()        // under `lock`

    // Route and turn notes for the connection log.
    private var routeLogLines: [String] = []
    private var lastLoggedTurn = ""

    // Greeting screen: its picture (cut to the frame) and the bike's name.
    private var greetingImage: UIImage?
    private var bikeName = ""
    private var greeted = false             // once per Connect, not on reconnects
    private var greetingGeneration = 0

    private lazy var fuelFinder = FuelFinder(log: { DashLog.shared.add($0) })
    private var rangeThisConnection: Int?

    private let log = DashLog.shared
    private let wifiWatcher = DashWiFiWatcher()

    // "Dash lost" lock-screen alert (navigating, moving, lost for 30 s).
    private static let lostAlertID = "dash-lost"
    private var lostGeneration = 0
    private var lostAlertSent = false

    init() {
        reloadGreeting()
        NotificationCenter.default.addObserver(forName: .dashSettingsRestored, object: nil, queue: .main) { [weak self] _ in
            self?.reloadGreeting()
            self?.screensChanged()
        }
        frameData.screen = screen       // didSet doesn't run for the first value
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.videoQueue.async { self?.restartEncoderIfNeeded(force: true) }
        }
    }

    /// Demo mode only (screenshots): looks connected; nothing is sent.
    func demoConnected() {
        guard Demo.isActive else { return }
        state = .connected
        message = nil
        videoStatus = "Streaming (software encoder)"
        framesSent = 18_342
        fuelRange = FuelRange(km: 142, at: Date())
        screen = .navigation
    }

    var isActive: Bool { state != .idle && state != .failed }
    var isConnected: Bool { state == .connected }

    // MARK: Connect / disconnect

    func connect(routeTitle: String) {
        guard !joiningWiFi else { return }
        if link != nil {
            // Connect tapped while a quiet reconnect attempt is running (e.g.
            // after rejoining the dash Wi-Fi in iPhone Settings): start over
            // instead of ignoring the tap.
            guard reconnecting else { return }
            log.add("Connect tapped while reconnecting – starting a fresh connection")
            link?.stop()
            link = nil
        }
        guard !AppSettings.dashSSID.isEmpty else {
            state = .failed
            message = "Enter your dash Wi-Fi name (SSID) in Dash settings first."
            return
        }
        UIDevice.current.isBatteryMonitoringEnabled = true
        cancelReconnect()
        log.beginSession()
        wifiWatcher.start(dashIP: AppSettings.dashIP, log: log)
        routeLogLines.forEach { log.add($0) }
        lastLoggedTurn = ""
        greeted = false
        rangeThisConnection = nil
        self.routeTitle = routeTitle.isEmpty ? "Moto Deck" : routeTitle
        guard AppSettings.dashJoinWiFi else {
            openLink(requireReply: false)
            return
        }
        // Like the official app: ask iOS to switch to the dash Wi-Fi first.
        connectGeneration += 1
        let generation = connectGeneration
        joiningWiFi = true
        state = .connecting
        message = "Joining the dash Wi-Fi…"
        DashWiFi.join(ssid: AppSettings.dashSSID, password: AppSettings.dashPassword) { [weak self] outcome in
            guard let self, generation == self.connectGeneration else { return }
            self.log.add(outcome.logText)
            // A fresh join needs a moment before the dash is reachable.
            let wait: Double
            if case .joined = outcome { wait = 3 } else { wait = 0 }
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self, generation == self.connectGeneration else { return }
                self.joiningWiFi = false
                self.openLink(requireReply: false)
            }
        }
    }

    /// While reconnecting: asks iOS to rejoin the dash Wi-Fi (the phone
    /// often falls back to mobile data or another network when the bike is
    /// switched off). Quiet if it is already joined.
    private func rejoinWiFiIfEnabled() {
        guard AppSettings.dashJoinWiFi, !AppSettings.dashSSID.isEmpty else { return }
        DashWiFi.join(ssid: AppSettings.dashSSID, password: AppSettings.dashPassword) { [weak self] outcome in
            if case .alreadyJoined = outcome { return }
            self?.log.add(outcome.logText)
        }
    }

    private func openLink(requireReply: Bool) {
        var config = DashLink.Config(ssid: AppSettings.dashSSID, dashIP: AppSettings.dashIP, mode: AppSettings.dashMode,
                                     hostname: AppSettings.dashHostname,
                                     routeTitle: routeTitle,
                                     frameRate: AppSettings.dashFPS,
                                     replyToCommands: AppSettings.dashReplyCommands)
        config.requireReply = requireReply
        // Never leave an old link holding ports 2000/2002 open.
        link?.stop()
        link = nil
        let newLink = DashLink(config: config)
        newLink.goldBarTest = goldBarTest
        newLink.navProvider = { [weak self] in
            guard let self else { return DashNav() }
            self.lock.lock(); defer { self.lock.unlock() }
            var values = self.navValues
            values.kmFormat = .km      // confirmed on the bike 2026-12-23
            if let code = self.frameData.iconTestCode { values.maneuver = UInt8(code) }
            return values
        }
        newLink.onButton = { [weak self] button in
            DispatchQueue.main.async { self?.handle(button) }
        }
        newLink.onFuelRange = { [weak self] km in
            DispatchQueue.main.async { self?.fuelRangeHeard(km) }
        }
        newLink.onStateChange = { [weak self, weak newLink] newState, msg in
            DispatchQueue.main.async {
                // Ignore late news from a link that was already replaced or stopped.
                guard let self, let newLink, self.link === newLink else { return }
                self.linkChanged(newState, msg)
            }
        }
        link = newLink
        if !requireReply {
            message = nil
            state = .connecting
        }
        newLink.start()
    }

    func disconnect() {
        connectGeneration += 1
        joiningWiFi = false
        cancelReconnect()
        stopIconTest()
        stopVideo()
        link?.stop()
        link = nil
        wifiWatcher.stop()
        clearLostAlert()
        state = .idle
        log.endSession()
    }

    private func linkChanged(_ newState: DashLink.State, _ msg: String?) {
        if reconnecting {
            // Keep showing "Dash not responding" while retrying quietly.
            switch newState {
            case .connected:
                log.add("Reconnected to the dash after \(reconnectAttempts) attempt(s)")
                clearLostAlert()
                cancelReconnect()
                state = .connected
                message = nil
                greetIfWanted()
                startVideo()
            case .failed:
                link = nil
                scheduleReconnect()
            default:
                break
            }
            return
        }
        state = newState
        if let msg { message = msg }
        switch newState {
        case .connected:
            clearLostAlert()
            greetIfWanted()
            startVideo()
        case .failed:
            stopVideo()
            link = nil
            if msg == DashLink.noAnswer { startWaiting() }
        case .idle:
            stopVideo()
        case .lost:
            stopVideo()
            link = nil
            reconnecting = true
            reconnectAttempts = 0
            reconnectUntil = Date().addingTimeInterval(20 * 60)
            message = "Dash not responding (bike off or Wi-Fi lost). Reconnecting automatically when it's back…"
            scheduleLostAlert()
            scheduleReconnect()
        default:
            break
        }
    }

    /// The first try got no answer: keep trying quietly (every 5 s for 20
    /// min) so the dash connects by itself once the bike is on – e.g.
    /// navigation started indoors before walking to the bike.
    private func startWaiting() {
        reconnecting = true
        reconnectAttempts = 0
        reconnectUntil = Date().addingTimeInterval(20 * 60)
        state = .waiting
        message = "No answer yet. Switch the bike on and make sure the phone is on the dash Wi-Fi (\(AppSettings.dashSSID)) – Moto Deck keeps trying for 20 minutes."
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        guard reconnecting, let until = reconnectUntil else { return }
        guard Date() < until else {
            log.add("Gave up reconnecting after 20 minutes")
            cancelReconnect()
            state = .failed
            message = "Lost the dash. Tap Connect when the bike is on."
            wifiWatcher.stop()
            log.endSession()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.reconnecting, self.link == nil else { return }
            self.reconnectAttempts += 1
            // Log only now and then: a parked bike can take many tries.
            if self.reconnectAttempts == 1 || self.reconnectAttempts % 10 == 0 {
                self.log.add("Reconnect attempt \(self.reconnectAttempts)… " + DashNetInfo.wifiSummary(dashIP: AppSettings.dashIP))
            }
            if self.reconnectAttempts == 1 || self.reconnectAttempts % 12 == 0 { self.rejoinWiFiIfEnabled() }
            self.openLink(requireReply: true)
        }
    }

    private func cancelReconnect() {
        reconnecting = false
        reconnectUntil = nil
    }

    // MARK: Garage values for the Ride stats screen

    /// Odometer and the nearest maintenance item, from SwiftData (main thread).
    func setGarage(bikeName: String, odometerKm: Double?, serviceDueKm: Double?, serviceName: String) {
        self.bikeName = bikeName
        mutate {
            $0.odometerKm = odometerKm
            $0.serviceDueKm = serviceDueKm
            $0.serviceDueName = serviceName
        }
    }

    // MARK: Fuel range

    private static let lowRangeID = "low-range"
    private static let lowRangeAlertedKey = "lowRangeAlerted"

    /// A fuel range packet from the dash (main thread).
    private func fuelRangeHeard(_ km: Int) {
        // 0xFFFF and other nonsense means "no value" – ignore it.
        guard km >= 0, km < 2000 else { return }
        let now = Date()
        let changed = fuelRange?.km != km
        fuelRange = FuelRange(km: km, at: now)
        rangeThisConnection = km
        mutate { $0.fuelRangeKm = km }
        FuelRange.save(km: km, at: now)
        if changed { log.add("Fuel range \(km) km (from the dash)") }
        checkLowRange(km)
    }

    /// One notification when the range falls to the limit; armed again
    /// after refuelling (range back 15 km above the limit).
    private func checkLowRange(_ km: Int) {
        let limit = AppSettings.lowRangeKm
        guard limit > 0 else { return }
        let defaults = UserDefaults.standard
        let alerted = defaults.bool(forKey: Self.lowRangeAlertedKey)
        if km >= limit + 15 {
            if alerted { defaults.set(false, forKey: Self.lowRangeAlertedKey) }
            return
        }
        guard km <= limit, !alerted else { return }
        defaults.set(true, forKey: Self.lowRangeAlertedKey)
        NotificationService.notifyNow(id: Self.lowRangeID, title: "Fuel range \(km) km",
                                      body: "The dash shows about \(km) km of fuel left. Time to look for a fuel station.")
        log.add("Sent low fuel range notification (\(km) km, limit \(limit) km)")
    }

    // MARK: "Dash lost" alert

    /// The link was lost: in 30 s, if it is still down while navigating and
    /// moving, put a notification on the lock screen so the rider knows the
    /// dash went blank and how to get it back (2026-12-24 ride: the phone
    /// silently left the dash Wi-Fi mid-ride).
    private func scheduleLostAlert() {
        lostGeneration += 1
        let generation = lostGeneration
        let speedAtLoss = currentSpeedKmh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, generation == self.lostGeneration else { return }
            guard self.reconnecting, self.state != .connected, !self.lostAlertSent else { return }
            guard AppSettings.dashLostAlert, self.isNavigating() else { return }
            guard max(speedAtLoss, self.currentSpeedKmh()) >= 8 else { return }
            self.lostAlertSent = true
            let ssid = AppSettings.dashSSID
            NotificationService.notifyNow(
                id: Self.lostAlertID,
                title: "Dash disconnected",
                body: "Moto Deck lost the dash. At your next stop, open iPhone Settings → Wi-Fi and pick \(ssid.isEmpty ? "the dash Wi-Fi" : ssid); Moto Deck reconnects by itself.")
            self.log.add("Sent 'dash lost' notification (dash silent for 30 s while navigating)")
        }
    }

    /// Back again or stopped: cancel a pending check and take the alert away.
    private func clearLostAlert() {
        lostGeneration += 1
        if lostAlertSent {
            NotificationService.remove(ids: [Self.lostAlertID])
            lostAlertSent = false
        }
    }

    private func currentSpeedKmh() -> Double {
        lock.lock(); defer { lock.unlock() }
        return frameData.speedKmh
    }

    private func isNavigating() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return frameData.nav != nil
    }

    // MARK: Turn-icon check

    /// Shows each turn icon Moto Deck uses for 3 s, with its name on the dash.
    func startIconCheck() {
        showCheckedIcon(0)
        iconTestTimer?.invalidate()
        iconTestTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.iconCheckIndex + 1 >= self.iconCheckList.count {
                self.stopIconTest()
            } else {
                self.showCheckedIcon(self.iconCheckIndex + 1)
            }
        }
    }

    /// Previous / next icon by hand (stops the automatic run).
    func stepIconTest(_ delta: Int) {
        guard iconTestCode != nil else { return }
        iconTestTimer?.invalidate()
        iconTestTimer = nil
        showCheckedIcon(max(0, min(iconCheckList.count - 1, iconCheckIndex + delta)))
    }

    private var iconCheckList: [(name: String, code: UInt8)] {
        DashManeuverCode.checkList(leftHandTraffic: AppSettings.leftHandTraffic).map { (name: $0.name, code: $0.code) }
    }

    private func showCheckedIcon(_ index: Int) {
        let list = iconCheckList
        guard index < list.count else { return }
        iconCheckIndex = index
        setIconTestCode(Int(list[index].code), name: list[index].name)
    }

    func stopIconTest() {
        iconTestTimer?.invalidate()
        iconTestTimer = nil
        guard iconTestCode != nil else { return }
        setIconTestCode(nil)
        log.add("Turn icon test stopped")
    }

    private func setIconTestCode(_ code: Int?, name: String? = nil) {
        iconTestCode = code
        iconTestName = name
        mutate {
            $0.iconTestCode = code
            $0.iconTestName = name
        }
        if let code { log.add(String(format: "Turn icon test: code 0x%02X (%d)%@", code, code, name.map { " – " + $0 } ?? "")) }
        link?.pushNavNow()
    }

    // MARK: Clock

    /// Sends the phone's time of day (`06 06`) again.
    func sendPhoneTime() {
        link?.sendPhoneTime()
    }

    // MARK: Video

    private func startVideo() {
        fps = AppSettings.dashFPS
        let enc: DashVideoEncoder
        if AppSettings.dashEncoder == "hardware" {
            enc = H264Encoder(fps: fps, bitrate: fps <= 4 ? 204_800 : 350_000)
        } else {
            enc = SoftwareH264Encoder(fps: fps, bitrate: AppSettings.dashVideoKbps * 1000)
        }
        guard let sender = RTPSender(ip: AppSettings.dashIP) else {
            log.add("ERROR: couldn't open the video socket")
            videoStatus = "Video socket error"
            return
        }
        enc.onAccessUnit = { [weak self] au in
            sender.send(au)
            if sender.framesSent % 60 == 0 { DashLog.shared.add(sender.statsLine()) }
            if au.isKeyframe, let self {
                let frames = sender.framesSent
                DispatchQueue.main.async { self.framesSent = frames }
            }
        }
        enc.onError = { [weak self] status in
            guard let self else { return }
            self.log.add("Encoder error \(status) – iOS blocks the hardware encoder while the phone is locked. Use the software encoder (Dash settings).")
            self.videoQueue.async { self.encoder?.stop() }
            DispatchQueue.main.async {
                self.videoStatus = "Paused – hardware encoder stopped (switch to Software in Dash settings)"
            }
        }
        let status = enc.start()
        log.add(status == noErr ? "Video encoder started (\(enc.name), \(fps) fps)" : "Video encoder failed to start: \(status)")
        rtp = sender
        videoStatus = status == noErr ? "Streaming (\(enc.name) encoder)" : "Encoder error \(status)"
        videoQueue.async {
            self.encoder = enc
            self.frameIndex = 0
        }
        let timer = DispatchSource.makeTimerSource(queue: videoQueue)
        timer.schedule(deadline: .now() + 0.1, repeating: 1.0 / Double(fps), leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in self?.renderFrame() }
        timer.resume()
        frameTimer = timer
    }

    private func stopVideo() {
        frameTimer?.cancel()
        frameTimer = nil
        videoQueue.async {
            self.encoder?.stop()
            self.encoder = nil
        }
        rtp = nil
        videoStatus = "Idle"
    }

    private func restartEncoderIfNeeded(force: Bool = false) {
        guard let enc = encoder, !enc.isReady else { return }
        guard force || Date().timeIntervalSince(lastRestart) > 3 else { return }
        lastRestart = Date()
        let status = enc.start()
        if status == noErr {
            log.add("Video encoder restarted")
            frameIndex = 0
            DispatchQueue.main.async { self.videoStatus = "Streaming (\(enc.name) encoder)" }
        }
    }

    /// Runs on videoQueue.
    private func renderFrame() {
        guard let enc = encoder else { return }
        if !enc.isReady {
            restartEncoderIfNeeded()
            return
        }
        lock.lock()
        let data = frameData
        lock.unlock()
        let began = ProcessInfo.processInfo.systemUptime
        guard let buffer = renderer.makePixelBuffer(data) else { return }
        enc.encode(buffer, frameIndex: frameIndex, forceKeyframe: frameIndex % Int64(max(1, fps)) == 0)
        frameIndex += 1
        let spent = ProcessInfo.processInfo.systemUptime - began
        lock.lock()
        health.addFrame(seconds: spent)
        lock.unlock()
    }

    // MARK: Data from the app

    /// Every GPS fix: one "Map:" line in the log each half minute, to tell a
    /// GPS, phone or Wi-Fi problem apart when the map isn't smooth.
    func noteFix(_ loc: CLLocation, heading: Double) {
        guard isConnected else { return }
        lock.lock()
        let line = health.addFix(age: Date().timeIntervalSince(loc.timestamp), accuracy: loc.horizontalAccuracy,
                                 speedKmh: max(0, loc.speed) * 3.6, course: loc.course, heading: heading,
                                 now: ProcessInfo.processInfo.systemUptime)
        lock.unlock()
        if let line { log.add(line + (ProcessInfo.processInfo.isLowPowerModeEnabled ? ", Low Power Mode on" : "")) }
    }

    private func mutate(_ change: (inout DashFrameData) -> Void) {
        lock.lock()
        change(&frameData)
        lock.unlock()
    }

    func setRoute(_ route: PlannedRoute?) {
        renderer.setRoute(route?.points ?? [])
        routeLogLines = route.map(Self.describe) ?? []
        lastLoggedTurn = ""
        if isActive { routeLogLines.forEach { log.add($0) } }
    }

    /// The route's turn list for the log: Google's text and code, where the
    /// turn is, and which way the line actually bends there (to check
    /// Google's left/right against the map).
    private static func describe(_ route: PlannedRoute) -> [String] {
        var lines = [String(format: "Route to %@: %.1f km, %d steps (%@)", route.destinationName,
                            route.distanceMeters / 1000, route.steps.count, route.travelMode)]
        for (i, step) in route.steps.enumerated() {
            let at = route.coordinate(atDistance: step.startDistance)
            let bend = route.bend(atDistance: step.startDistance)
            let side = abs(bend) < 20 ? "straight" : (bend > 0 ? "right" : "left")
            lines.append(String(format: "  %d. at %.1f km (%.5f, %.5f) %@ [%@] – line bends %@ %+.0f°",
                                i + 1, step.startDistance / 1000, at.latitude, at.longitude,
                                step.instruction.isEmpty ? "(no text)" : step.instruction,
                                step.googleManeuver.isEmpty ? "-" : step.googleManeuver, side, bend))
        }
        return lines
    }

    func update(speedKmh: Double, tripKm: Double, rideSeconds: Double, averageKmh: Double,
                nav: NavSnapshot?, location: CLLocationCoordinate2D?, course: Double,
                altitude: Double? = nil, climbMeters: Double = 0, topSpeedKmh: Double = 0) {
        let level = UIDevice.current.batteryLevel
        let battery = level < 0 ? 100 : Int(level * 100)
        link?.batteryPercent = battery
        let safeInset = AppSettings.dashSafeInset
        let theme = DashMapTheme.current(at: location)
        let showTraffic = AppSettings.dashTraffic
        let captionPlace = AppSettings.dashCaptionPlace
        let statsBig = DashStat.chosenBig
        let statsSmall = DashStat.chosenSmall
        let greeting = DashGreeting.current(image: greetingImage, bikeName: bikeName)
        let wantsFuel = isConnected && AppSettings.dashNearestFuel
        let fuel = wantsFuel ? fuelFinder.update(range: rangeThisConnection, limit: AppSettings.lowRangeKm, here: location) : nil
        mutate {
            $0.speedKmh = speedKmh
            $0.tripKm = tripKm
            $0.rideSeconds = rideSeconds
            $0.averageKmh = averageKmh
            $0.nav = nav
            $0.location = location
            $0.altitude = altitude
            $0.climbMeters = climbMeters
            $0.topSpeedKmh = topSpeedKmh
            $0.statsBig = statsBig
            $0.statsSmall = statsSmall
            $0.greeting = greeting
            $0.fuelStation = fuel
            $0.course = course
            $0.phoneBattery = battery
            $0.safeInset = safeInset
            $0.mapTheme = theme
            $0.showTraffic = showTraffic
            $0.captionPlace = captionPlace
        }
        lock.lock()
        if let nav {
            navValues = DashNav(maneuver: DashManeuverCode.code(for: nav.maneuver, instruction: nav.instruction,
                                                                arrived: nav.arrived),
                                toTurn: nav.distanceToTurn, remaining: nav.remainingMeters,
                                remainingSeconds: nav.remainingSeconds)
        } else {
            navValues = DashNav()
        }
        lock.unlock()
        logTurnChange(nav, location: location)
    }

    /// One log line whenever the next turn changes, with where we were.
    private func logTurnChange(_ nav: NavSnapshot?, location: CLLocationCoordinate2D?) {
        guard isActive, let nav else { return }
        let key = nav.instruction + "|" + nav.maneuver.rawValue
        guard key != lastLoggedTurn else { return }
        lastLoggedTurn = key
        let here = location.map { String(format: " at (%.5f, %.5f)", $0.latitude, $0.longitude) } ?? ""
        log.add(String(format: "Next turn: %@ [%@] in %.0f m, %.1f km left%@",
                       nav.instruction, nav.maneuver.rawValue, nav.distanceToTurn,
                       nav.remainingMeters / 1000, here))
    }

    /// `id` = `DashImage.createdAt`, so the same picture stays on the dash when
    /// the order changes.
    func setImages(_ list: [(id: Date, data: Data, caption: String, crop: DashImageCrop)]) {
        // Each picture cut to the 526×300 frame with the rider's zoom and
        // position (default: fills the frame, centred).
        let prepared: [(id: Date, image: UIImage, caption: String)] = list.compactMap { item in
            guard let image = UIImage(data: item.data), image.size.width > 0, image.size.height > 0 else { return nil }
            return (id: item.id, image: item.crop.render(image), caption: item.caption)
        }
        let shownID = shownImage?.id
        images = prepared
        if let index = prepared.firstIndex(where: { $0.id == shownID }) { imageIndex = index }
        if imageIndex >= images.count { imageIndex = 0 }
        applyImage()
    }

    private func applyImage() {
        let current = images.isEmpty ? nil : images[imageIndex]
        mutate {
            $0.image = current?.image
            $0.imageCaption = current?.caption ?? ""
        }
        shownImage = current.map { ShownImage(id: $0.id, number: imageIndex + 1, count: images.count) }
    }

    func nextImage() {
        guard !images.isEmpty else { return }
        imageIndex = (imageIndex + 1) % images.count
        applyImage()
    }

    /// The picture "My images" is on, as the dash would show it, whatever
    /// screen the dash is on now. A picture without a caption gets a sample
    /// one, so the caption position can be judged.
    func previewMyImage() -> UIImage? {
        lock.lock()
        let picture = frameData.image
        let caption = frameData.imageCaption
        lock.unlock()
        guard let picture else { return nil }
        var data = DashFrameData()
        data.screen = .images
        data.image = picture
        data.imageCaption = caption.isEmpty ? "Caption" : caption
        data.captionPlace = AppSettings.dashCaptionPlace
        data.safeInset = AppSettings.dashSafeInset
        return DashRenderer().makeImage(data)
    }

    // MARK: Greeting

    /// Reads the greeting picture again (after picking, adjusting, removing
    /// or restoring it).
    func reloadGreeting() {
        greetingImage = FileStore.loadImage(DashGreeting.imageFile).map { AppSettings.dashGreetingCrop.render($0) }
        objectWillChange.send()
    }

    /// The greeting with the current settings, for its options page.
    func previewGreeting() -> UIImage {
        var data = DashFrameData()
        data.screen = .greeting
        data.greeting = greeting(with: greetingImage)
        data.safeInset = AppSettings.dashSafeInset
        return DashRenderer().makeImage(data)
    }

    func greeting(with picture: UIImage?) -> DashGreeting {
        DashGreeting.current(image: picture, bikeName: bikeName)
    }

    var hasGreetingImage: Bool { greetingImage != nil }

    /// A few seconds of greeting on the first connection after tapping
    /// Connect or starting a ride; not when reconnecting or already moving.
    private func greetIfWanted() {
        guard !greeted else { return }
        greeted = true
        guard AppSettings.dashGreetingOnConnect, currentSpeedKmh() < 8 else { return }
        let greeting = DashGreeting.current(image: greetingImage, bikeName: bikeName)
        mutate {
            $0.greeting = greeting
            $0.briefScreen = .greeting
        }
        greetingGeneration += 1
        let generation = greetingGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + DashGreeting.connectSeconds) { [weak self] in
            guard let self, generation == self.greetingGeneration else { return }
            self.mutate { $0.briefScreen = nil }
        }
    }

    // MARK: Screens on / off

    /// Switches a screen on or off for the pickers and the joystick. The
    /// last one stays on.
    func setScreen(_ item: DashScreen, on: Bool) {
        var list = screens
        if on { list.append(item) } else { list.removeAll { $0 == item } }
        guard !list.isEmpty else { return }
        AppSettings.dashScreensOn = list
        screensChanged()
    }

    private func screensChanged() {
        screens = AppSettings.dashScreensOn
        if !screens.contains(screen) { screen = AppSettings.fallbackScreen }
    }

    func previewImage() -> UIImage {
        lock.lock()
        var data = frameData
        lock.unlock()
        data.greeting = DashGreeting.current(image: greetingImage, bikeName: bikeName)
        data.safeInset = AppSettings.dashSafeInset
        data.mapTheme = DashMapTheme.current(at: data.location)
        data.showTraffic = AppSettings.dashTraffic
        data.captionPlace = AppSettings.dashCaptionPlace
        return renderer.makeImage(data)
    }

    /// Starting navigation shows the map, without changing the rider's own
    /// remembered screen. With the Map switched off the dash stays as it is.
    func showMapForNavigation() {
        guard screens.contains(.routeSketch) else { return }
        switchingForNavigation = true
        screen = .routeSketch
        switchingForNavigation = false
    }

    // MARK: Handlebar joystick

    private func handle(_ button: DashButton) {
        let all = screens
        let index = all.firstIndex(of: screen) ?? 0
        lock.lock()
        let greetingShown = frameData.briefScreen != nil
        lock.unlock()
        if greetingShown {
            // The first press only ends the greeting.
            mutate { $0.briefScreen = nil }
            return
        }
        switch button {
        case .right:
            screen = all[(index + 1) % all.count]
        case .left:
            screen = all[(index + all.count - 1) % all.count]
        case .down, .click:
            if screen == .images { nextImage() } else { screen = all[(index + 1) % all.count] }
        }
    }

    // MARK: Diagnostics

    /// Checks packet bytes against the Python reference and RSA on this phone.
    /// Returns the result lines (each starts with PASS or FAIL) and logs them.
    @discardableResult
    func runSelfTest() -> [String] {
        var results = K1G.selfTest()
        do {
            // A throwaway 1024-bit key proves RSA encryption works on this phone.
            let attrs: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
                                        kSecAttrKeySizeInBits as String: 1024]
            var error: Unmanaged<CFError>?
            if let priv = SecKeyCreateRandomKey(attrs as CFDictionary, &error),
               let pub = SecKeyCopyPublicKey(priv),
               let der = SecKeyCopyExternalRepresentation(pub, &error) as Data? {
                // PKCS#1 DER: SEQUENCE { INTEGER n, INTEGER e } – pull n and e back out.
                let (n, e) = try Self.parseRSAPublicKey([UInt8](der))
                let ct = try K1G.encryptSessionKey(ssid: "RE_TEST", modulusHex: K1G.hex(n), exponentHex: K1G.hex(e),
                                                   aesKey: K1G.randomKey())
                results.append(ct.count == 128 ? "PASS RSA session key (128 bytes)" : "FAIL RSA size \(ct.count)")
            } else {
                results.append("FAIL RSA key generation")
            }
        } catch {
            results.append("FAIL RSA: \(error.localizedDescription)")
        }
        // The encoder must produce a decodable keyframe of the right size.
        let core = SoftH264Core(width: 526, height: 300)
        let idr = core.encode(forceIDR: true)
        results.append(idr.isIDR && idr.nal.count > 100 ? "PASS video encoder (keyframe \(idr.nal.count) bytes)"
                                                         : "FAIL video encoder")
        log.add("Protocol self-test:")
        for line in results { log.add(line) }
        return results
    }

    private static func parseRSAPublicKey(_ der: [UInt8]) throws -> ([UInt8], [UInt8]) {
        var i = 0
        func readLength() -> Int {
            let first = Int(der[i]); i += 1
            if first < 0x80 { return first }
            var len = 0
            for _ in 0..<(first & 0x7F) { len = (len << 8) | Int(der[i]); i += 1 }
            return len
        }
        guard der.count > 4, der[i] == 0x30 else { throw NSError(domain: "DER", code: 1) }
        i += 1
        _ = readLength()
        guard der[i] == 0x02 else { throw NSError(domain: "DER", code: 2) }
        i += 1
        let nLen = readLength()
        let n = Array(der[i..<(i + nLen)]); i += nLen
        guard der[i] == 0x02 else { throw NSError(domain: "DER", code: 3) }
        i += 1
        let eLen = readLength()
        let e = Array(der[i..<(i + eLen)])
        return (n, e)
    }
}

/// Fuel range as the dash reported it, and when.
struct FuelRange {
    let km: Int
    let at: Date

    static var saved: FuelRange? {
        let d = UserDefaults.standard
        guard let km = d.object(forKey: SettingsKey.lastFuelRange) as? Int else { return nil }
        let at = Date(timeIntervalSinceReferenceDate: d.double(forKey: SettingsKey.lastFuelRangeAt))
        return FuelRange(km: km, at: at)
    }

    static func save(km: Int, at: Date) {
        let d = UserDefaults.standard
        d.set(km, forKey: SettingsKey.lastFuelRange)
        d.set(at.timeIntervalSinceReferenceDate, forKey: SettingsKey.lastFuelRangeAt)
    }

    /// "47 km" now, or "47 km · 2 hours ago" when it is old news.
    var text: String {
        let age: TimeInterval = Date().timeIntervalSince(at)
        if age < 120 { return "\(km) km" }
        return "\(km) km · " + at.formatted(.relative(presentation: .named))
    }
}
