import Foundation
import VideoToolbox
import CoreMedia
import CoreVideo

/// What DashController needs from a video encoder.
protocol DashVideoEncoder: AnyObject {
    var onAccessUnit: ((H264Encoder.AccessUnit) -> Void)? { get set }
    var onError: ((OSStatus) -> Void)? { get set }
    var isReady: Bool { get }
    var name: String { get }
    func start() -> OSStatus
    func stop()
    func encode(_ pixelBuffer: CVPixelBuffer, frameIndex: Int64, forceKeyframe: Bool)
}

/// H.264 Baseline encoder tuned like the stock app's stream:
/// 526×300, ~4 fps, ~200 kbit/s, one keyframe per second, no B-frames.
/// Uses the hardware encoder, which iOS usually stops while the phone is locked.
final class H264Encoder: DashVideoEncoder {
    struct AccessUnit {
        var nals: [[UInt8]]
        var isKeyframe: Bool
        var sps: [UInt8]?
        var pps: [UInt8]?
    }

    let width: Int
    let height: Int
    let fps: Int
    let bitrate: Int
    var onAccessUnit: ((AccessUnit) -> Void)?
    var onError: ((OSStatus) -> Void)?
    let name = "hardware"

    private var session: VTCompressionSession?
    private let lock = NSLock()

    init(width: Int = 526, height: Int = 300, fps: Int = 4, bitrate: Int = 204_800) {
        self.width = width
        self.height = height
        self.fps = fps
        self.bitrate = bitrate
    }

    var isReady: Bool {
        lock.lock(); defer { lock.unlock() }
        return session != nil
    }

    func start() -> OSStatus {
        stop()
        var newSession: VTCompressionSession?
        let status = VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height),
                                                codecType: kCMVideoCodecType_H264, encoderSpecification: nil,
                                                imageBufferAttributes: nil, compressedDataAllocator: nil,
                                                outputCallback: nil, refcon: nil,
                                                compressionSessionOut: &newSession)
        guard status == noErr, let s = newSession else { return status }

        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_Baseline_4_1)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_H264EntropyMode, value: kVTH264EntropyMode_CAVLC)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: fps))
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: NSNumber(value: 1))
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: bitrate))
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: fps))
        VTCompressionSessionPrepareToEncodeFrames(s)

        lock.lock()
        session = s
        lock.unlock()
        return noErr
    }

    func stop() {
        lock.lock()
        let s = session
        session = nil
        lock.unlock()
        if let s {
            VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(s)
        }
    }

    func encode(_ pixelBuffer: CVPixelBuffer, frameIndex: Int64, forceKeyframe: Bool) {
        lock.lock()
        let s = session
        lock.unlock()
        guard let s else { return }
        let pts = CMTime(value: frameIndex, timescale: CMTimeScale(fps))
        let props: CFDictionary? = forceKeyframe
            ? [kVTEncodeFrameOptionKey_ForceKeyFrame as String: true] as CFDictionary
            : nil
        let status = VTCompressionSessionEncodeFrame(s, imageBuffer: pixelBuffer, presentationTimeStamp: pts,
                                                     duration: .invalid, frameProperties: props,
                                                     infoFlagsOut: nil) { [weak self] status, _, sample in
            guard let self else { return }
            if status != noErr {
                self.onError?(status)
                return
            }
            if let sample, let au = self.parse(sample) { self.onAccessUnit?(au) }
        }
        if status != noErr {
            onError?(status)
        }
    }

    private func parse(_ sample: CMSampleBuffer) -> AccessUnit? {
        var isKey = true
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]],
           let first = attachments.first,
           let notSync = first[kCMSampleAttachmentKey_NotSync] as? Bool {
            isKey = !notSync
        }

        var sps: [UInt8]?
        var pps: [UInt8]?
        var headerLength: Int32 = 4
        if isKey, let format = CMSampleBufferGetFormatDescription(sample) {
            for index in 0..<2 {
                var ptr: UnsafePointer<UInt8>?
                var size = 0
                var count = 0
                let st = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    format, parameterSetIndex: index, parameterSetPointerOut: &ptr,
                    parameterSetSizeOut: &size, parameterSetCountOut: &count,
                    nalUnitHeaderLengthOut: &headerLength)
                if st == noErr, let ptr {
                    let bytes = Array(UnsafeBufferPointer(start: ptr, count: size))
                    if index == 0 { sps = bytes } else { pps = bytes }
                }
            }
        }

        guard let block = CMSampleBufferGetDataBuffer(sample) else { return nil }
        let total = CMBlockBufferGetDataLength(block)
        var data = [UInt8](repeating: 0, count: total)
        guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: total, destination: &data) == noErr else {
            return nil
        }

        // AVCC (length-prefixed) → individual NAL units
        var nals: [[UInt8]] = []
        let lenSize = Int(headerLength > 0 ? headerLength : 4)
        var offset = 0
        while offset + lenSize <= data.count {
            var nalLength = 0
            for i in 0..<lenSize { nalLength = (nalLength << 8) | Int(data[offset + i]) }
            offset += lenSize
            guard nalLength > 0, offset + nalLength <= data.count else { break }
            nals.append(Array(data[offset..<(offset + nalLength)]))
            offset += nalLength
        }
        return AccessUnit(nals: nals, isKeyframe: isKey, sps: sps, pps: pps)
    }
}

/// CPU encoder (SoftH264Core) behind the same interface. It keeps working
/// while the phone is locked, because it needs no hardware session.
final class SoftwareH264Encoder: DashVideoEncoder {
    var onAccessUnit: ((H264Encoder.AccessUnit) -> Void)?
    var onError: ((OSStatus) -> Void)?
    let name = "software"

    let width: Int
    let height: Int
    let fps: Int
    let bitrate: Int
    private var core: SoftH264Core?
    private let lock = NSLock()
    private let minQP = 22
    private let maxQP = 42

    init(width: Int = 526, height: Int = 300, fps: Int = 4, bitrate: Int = 500_000) {
        self.width = width
        self.height = height
        self.fps = fps
        self.bitrate = bitrate
    }

    var isReady: Bool {
        lock.lock(); defer { lock.unlock() }
        return core != nil
    }

    func start() -> OSStatus {
        let c = SoftH264Core(width: width, height: height)
        c.qp = 30
        lock.lock()
        core = c
        lock.unlock()
        return noErr
    }

    func stop() {
        lock.lock()
        core = nil
        lock.unlock()
    }

    /// Called on the video queue only.
    func encode(_ pixelBuffer: CVPixelBuffer, frameIndex: Int64, forceKeyframe: Bool) {
        lock.lock()
        let c = core
        lock.unlock()
        guard let c,
              CVPixelBufferGetWidth(pixelBuffer) == width,
              CVPixelBufferGetHeight(pixelBuffer) == height else { return }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly)
            return
        }
        c.loadBGRA(base.assumingMemoryBound(to: UInt8.self),
                   bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer))
        CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly)

        let out = c.encode(forceIDR: forceKeyframe)
        adaptQuality(c, bytes: out.nal.count, isIDR: out.isIDR)
        onAccessUnit?(H264Encoder.AccessUnit(nals: [out.nal], isKeyframe: out.isIDR,
                                             sps: out.isIDR ? c.sps() : nil,
                                             pps: out.isIDR ? c.pps() : nil))
    }

    /// Simple rate control: nudge the quantiser so full pictures stay near
    /// the bitrate budget. Mostly-skipped pictures are ignored, otherwise
    /// they'd drag the quality up and the next full picture would be huge.
    private func adaptQuality(_ c: SoftH264Core, bytes: Int, isIDR: Bool) {
        let total = c.mbW * c.mbH
        guard isIDR || c.lastSkipped < total / 2 else { return }
        let budget = Double(bitrate) / 8 / Double(max(1, fps))
        let allowed = isIDR ? budget * 2.5 : budget * 1.5
        let size = Double(bytes)
        if size > allowed * 1.25 && c.qp < maxQP {
            c.qp = min(maxQP, c.qp + (size > allowed * 2 ? 2 : 1))
        } else if size < allowed * 0.6 && c.qp > minQP {
            c.qp -= 1
        }
    }
}

/// RTP/H.264 sender matching what the Tripper dash accepts (see better-dash):
/// single-NAL or FU-A packets (no STAP-A), and on keyframes one compound
/// "SPS + PPS + IDR" payload with embedded Annex-B start codes.
final class RTPSender {
    private let socket: UDPSocket
    private let ip: String
    private let port: UInt16
    private let maxPayload = 1368
    private let ssrc = UInt32.random(in: 0...UInt32.max)
    private var seq = UInt16.random(in: 0...UInt16.max)
    private let tsBase = UInt32.random(in: 0...UInt32.max)
    private let start = Date()
    private var sps: [UInt8]?
    private var pps: [UInt8]?
    private(set) var packetsSent = 0
    private(set) var framesSent = 0
    private var loggedSPS = false
    // For the periodic "Video:" line in the connection log.
    private var statBytes = 0
    private var statFrames = 0
    private var statKeyframes = 0
    private var statLargest = 0
    private var statFailed = 0
    private var statSince = Date()

    init?(ip: String, port: UInt16 = 5000) {
        // Bind to an ephemeral port on Wi-Fi.
        guard let s = UDPSocket(port: 0, broadcast: false) else { return nil }
        socket = s
        self.ip = ip
        self.port = port
    }

    func send(_ au: H264Encoder.AccessUnit) {
        if var newSPS = au.sps {
            // Match the phone's constraint byte (67 42 00 29 …); the dash
            // seems to whitelist that shape.
            if newSPS.count >= 4 && (newSPS[0] & 0x1F) == 7 && newSPS[1] == 0x42 { newSPS[2] = 0x00 }
            sps = newSPS
            if !loggedSPS {
                loggedSPS = true
                DashLog.shared.add("Video SPS \(K1G.hex(newSPS)) PPS \(K1G.hex(au.pps ?? []))")
            }
        }
        if let newPPS = au.pps { pps = newPPS }

        var nals: [[UInt8]] = []
        var bundled = false
        for nal in au.nals {
            guard let first = nal.first else { continue }
            let type = first & 0x1F
            if type == 6 || type == 7 || type == 8 || type == 9 { continue }   // SEI/SPS/PPS/AUD
            if type == 5 && !bundled, let sps, let pps {
                nals.append(sps + [0, 0, 0, 1] + pps + [0, 0, 0, 1] + nal)
                bundled = true
            } else {
                nals.append(nal)
            }
        }
        guard !nals.isEmpty else { return }

        // Build the packet plan so the last packet carries the marker bit.
        var plan: [[UInt8]] = []
        for nal in nals {
            if nal.count <= maxPayload {
                plan.append(nal)
            } else {
                let indicator = (nal[0] & 0xE0) | 28
                let nalType = nal[0] & 0x1F
                let payload = nal[1...]
                let chunk = maxPayload - 2
                var offset = payload.startIndex
                while offset < payload.endIndex {
                    let end = min(offset + chunk, payload.endIndex)
                    var header = nalType
                    if offset == payload.startIndex { header |= 0x80 }
                    if end == payload.endIndex { header |= 0x40 }
                    plan.append([indicator, header] + payload[offset..<end])
                    offset = end
                }
            }
        }

        let ts = tsBase &+ UInt32(truncatingIfNeeded: Int64(Date().timeIntervalSince(start) * 90_000))
        // Big pictures are spread out a little: a burst of 20–40 UDP packets
        // can overflow the dash's Wi-Fi buffer, and a lost packet leaves part
        // of the old picture on screen (ghosting) until the next keyframe.
        let gap: useconds_t = plan.count > 6 ? 1_500 : 0
        var bytes = 0
        for (i, body) in plan.enumerated() {
            if gap > 0 && i > 0 { usleep(gap) }
            let marker: UInt8 = i == plan.count - 1 ? 0x80 : 0
            var packet: [UInt8] = [0x80, marker | 96,
                                   UInt8(seq >> 8), UInt8(seq & 0xFF),
                                   UInt8((ts >> 24) & 0xFF), UInt8((ts >> 16) & 0xFF),
                                   UInt8((ts >> 8) & 0xFF), UInt8(ts & 0xFF),
                                   UInt8((ssrc >> 24) & 0xFF), UInt8((ssrc >> 16) & 0xFF),
                                   UInt8((ssrc >> 8) & 0xFF), UInt8(ssrc & 0xFF)]
            packet += body
            bytes += packet.count
            if socket.send(packet, to: ip, port: port) == 0 { packetsSent += 1 } else { statFailed += 1 }
            seq &+= 1
        }
        framesSent += 1
        statFrames += 1
        statBytes += bytes
        statLargest = max(statLargest, bytes)
        if au.isKeyframe { statKeyframes += 1 }
    }

    /// One log line about the video since the last call.
    func statsLine() -> String {
        let seconds = max(0.001, Date().timeIntervalSince(statSince))
        let kbps = Double(statBytes) * 8 / 1000 / seconds
        let line = String(format: "Video: %d frames in %.0f s (%.1f fps), %.0f kbit/s, largest %d KB, %d keyframes, %d send errors",
                          statFrames, seconds, Double(statFrames) / seconds, kbps,
                          statLargest / 1024, statKeyframes, statFailed)
        statBytes = 0; statFrames = 0; statKeyframes = 0; statLargest = 0; statFailed = 0
        statSince = Date()
        return line
    }
}
