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
    @Published var screen: DashScreen = .navigation {
        didSet { mutate { $0.screen = screen } }
    }
    @Published var showGrid = false {
        didSet { mutate { $0.showGrid = showGrid } }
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
    private var navValues: (UInt8, Double, Double) = (K1G.maneuverContinue, 500, 500)
    private var images: [(UIImage, String)] = []
    private var imageIndex = 0

    private let log = DashLog.shared

    init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.videoQueue.async { self?.restartEncoderIfNeeded(force: true) }
        }
    }

    var isActive: Bool { state != .idle && state != .failed }
    var isConnected: Bool { state == .connected }

    // MARK: Connect / disconnect

    func connect(routeTitle: String) {
        guard link == nil else { return }
        let ssid = AppSettings.dashSSID
        guard !ssid.isEmpty else {
            state = .failed
            message = "Enter your dash Wi-Fi name (SSID) in Dash settings first."
            return
        }
        UIDevice.current.isBatteryMonitoringEnabled = true
        log.beginSession()
        let config = DashLink.Config(ssid: ssid, dashIP: AppSettings.dashIP, mode: AppSettings.dashMode,
                                     hostname: AppSettings.dashHostname,
                                     routeTitle: routeTitle.isEmpty ? "Moto Deck" : routeTitle,
                                     frameRate: AppSettings.dashFPS,
                                     replyToCommands: AppSettings.dashReplyCommands)
        let newLink = DashLink(config: config)
        newLink.navProvider = { [weak self] in
            guard let self else { return (K1G.maneuverContinue, 500, 500) }
            self.lock.lock(); defer { self.lock.unlock() }
            return self.navValues
        }
        newLink.onButton = { [weak self] button in
            DispatchQueue.main.async { self?.handle(button) }
        }
        newLink.onStateChange = { [weak self] newState, msg in
            DispatchQueue.main.async { self?.linkChanged(newState, msg) }
        }
        link = newLink
        message = nil
        state = .connecting
        newLink.start()
    }

    func disconnect() {
        stopVideo()
        link?.stop()
        link = nil
        state = .idle
        log.endSession()
    }

    private func linkChanged(_ newState: DashLink.State, _ msg: String?) {
        state = newState
        if let msg { message = msg }
        switch newState {
        case .connected:
            startVideo()
        case .failed:
            stopVideo()
            link = nil
        case .idle:
            stopVideo()
        default:
            break
        }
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
        guard let buffer = renderer.makePixelBuffer(data) else { return }
        enc.encode(buffer, frameIndex: frameIndex, forceKeyframe: frameIndex % Int64(max(1, fps)) == 0)
        frameIndex += 1
    }

    // MARK: Data from the app

    private func mutate(_ change: (inout DashFrameData) -> Void) {
        lock.lock()
        change(&frameData)
        lock.unlock()
    }

    func setRoute(_ points: [CLLocationCoordinate2D]) {
        renderer.setRoute(points)
    }

    func update(speedKmh: Double, tripKm: Double, rideSeconds: Double, averageKmh: Double,
                nav: NavSnapshot?, location: CLLocationCoordinate2D?, course: Double) {
        let level = UIDevice.current.batteryLevel
        let battery = level < 0 ? 100 : Int(level * 100)
        link?.batteryPercent = battery
        let safeInset = AppSettings.dashSafeInset
        mutate {
            $0.speedKmh = speedKmh
            $0.tripKm = tripKm
            $0.rideSeconds = rideSeconds
            $0.averageKmh = averageKmh
            $0.nav = nav
            $0.location = location
            $0.course = course
            $0.phoneBattery = battery
            $0.safeInset = safeInset
        }
        lock.lock()
        if let nav {
            navValues = (K1G.maneuverContinue, nav.distanceToTurn, nav.remainingMeters)
        } else {
            navValues = (K1G.maneuverContinue, 0, 0)
        }
        lock.unlock()
    }

    func setImages(_ list: [(Data, String)]) {
        let target = DashRenderer.size
        // Crop each picture to fill the whole dash frame (no black bars).
        let prepared: [(UIImage, String)] = list.compactMap { data, caption in
            guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
            let scale = max(target.width / image.size.width, target.height / image.size.height)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let origin = CGPoint(x: (target.width - size.width) / 2, y: (target.height - size.height) / 2)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let filled = UIGraphicsImageRenderer(size: target, format: format).image { _ in
                image.draw(in: CGRect(origin: origin, size: size))
            }
            return (filled, caption)
        }
        images = prepared
        if imageIndex >= images.count { imageIndex = 0 }
        applyImage()
    }

    private func applyImage() {
        let current = images.isEmpty ? nil : images[imageIndex]
        mutate {
            $0.image = current?.0
            $0.imageCaption = current?.1 ?? ""
        }
    }

    func nextImage() {
        guard !images.isEmpty else { return }
        imageIndex = (imageIndex + 1) % images.count
        applyImage()
    }

    func previewImage() -> UIImage {
        lock.lock()
        var data = frameData
        lock.unlock()
        data.safeInset = AppSettings.dashSafeInset
        return renderer.makeImage(data)
    }

    // MARK: Handlebar joystick

    private func handle(_ button: DashButton) {
        let all = DashScreen.allCases
        let index = all.firstIndex(of: screen) ?? 0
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
