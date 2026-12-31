import UIKit
import CoreLocation
import CoreVideo

enum DashScreen: Int, CaseIterable, Identifiable {
    case navigation, routeSketch, stats, images, greeting   // saved as numbers: add new ones at the end
    var id: Int { rawValue }

    /// The order in the app's screen pickers and on the bike (joystick
    /// right = next, left = previous, wrapping round).
    /// Screens the rider switched off are left out: see `AppSettings.dashScreensOn`.
    /// The greeting isn't one of them: it only shows for a few seconds after
    /// connecting (`DashFrameData.briefScreen`).
    static let allCases: [DashScreen] = [.routeSketch, .images, .stats, .navigation]

    var title: String {
        switch self {
        case .navigation: return "Turn arrow"
        case .routeSketch: return "Map"
        case .stats: return "Ride stats"
        case .images: return "My images"
        case .greeting: return "Greeting"
        }
    }

    var symbol: String {
        switch self {
        case .navigation: return "arrow.turn.up.right"
        case .routeSketch: return "map"
        case .stats: return "speedometer"
        case .images: return "photo.on.rectangle"
        case .greeting: return "hand.wave"
        }
    }
}

/// Everything the dash needs to draw one frame.
struct DashFrameData {
    var screen: DashScreen = .navigation
    /// Shown instead of `screen` for a few seconds (greeting after connecting).
    var briefScreen: DashScreen?
    var greeting = DashGreeting()
    /// Nearest fuel station, only while the range is low (see FuelFinder).
    var fuelStation: FuelFinder.Nearest?
    var speedKmh: Double = 0
    var tripKm: Double = 0
    var rideSeconds: Double = 0
    var averageKmh: Double = 0
    var phoneBattery: Int = 100
    var nav: NavSnapshot?
    var location: CLLocationCoordinate2D?
    /// GPS altitude in metres (nil when the phone has no good height fix).
    var altitude: Double?
    // Ride stats screen extras (see DashStat).
    var climbMeters: Double = 0
    var topSpeedKmh: Double = 0
    var fuelRangeKm: Int?
    /// Bike odometer from the Garage; the current ride is added when the
    /// app adds rides to the odometer (Settings → automatic odometer).
    var odometerKm: Double?
    var serviceDueKm: Double?
    var serviceDueName = ""
    var statsBig: DashStat = .speed
    var statsSmall: [DashStat] = DashStat.defaultSmall
    var course: Double = -1
    var image: UIImage?
    var imageCaption: String = ""
    var captionPlace: CaptionPlace = .bottomRight
    var safeInset: Double = 8
    var showGrid = false
    /// Turn-icon test: the code sent to the dash, drawn big so a video of
    /// the dash shows which icon belongs to which code.
    var iconTestCode: Int?
    var iconTestName: String?
    /// Dark or light map (the dash has a day and a night look).
    var mapTheme: MapTheme = .dark
    /// Live traffic colours on the map screen.
    var showTraffic = false
    var accent = UIColor(red: 1.0, green: 0.55, blue: 0.1, alpha: 1)
}

/// The part of the 526×300 picture that the round Tripper screen shows.
///
/// Measured from photos of the dash (2026-12-18): the picture sits inside a
/// circle, so its top corners are hidden behind the bezel, and the dash
/// draws its own turn bubble over the bottom-left corner. The settings
/// "safe-area margin" shrinks the circle; the alignment grid draws it.
struct DashViewport {
    static let center = CGPoint(x: 263, y: 250)
    static let fullRadius: CGFloat = 285
    /// The dash's own round turn bubble (maneuver icon + distance).
    static let bubble = CGRect(x: 0, y: 150, width: 158, height: 150)

    let radius: CGFloat

    init(margin: Double) {
        radius = Self.fullRadius - CGFloat(min(60, max(0, margin)))
    }

    /// Half the visible width at row `y` (0 when the row is hidden).
    func halfWidth(atY y: CGFloat) -> CGFloat {
        let dy = y - Self.center.y
        let s = radius * radius - dy * dy
        return s > 0 ? s.squareRoot() : 0
    }

    /// Highest row where a box of `width`, centred on the circle, still fits.
    func topY(forWidth width: CGFloat) -> CGFloat {
        let half = width / 2
        let s = radius * radius - half * half
        let dy: CGFloat = s > 0 ? s.squareRoot() : 0
        return max(4, Self.center.y - dy)
    }

    /// Right-most visible x over rows `y0...y1`.
    func maxX(from y0: CGFloat, to y1: CGFloat) -> CGFloat {
        let h = min(halfWidth(atY: y0), halfWidth(atY: y1))
        return min(DashRenderer.size.width - 4, Self.center.x + h)
    }
}

/// Draws dash frames with plain CoreGraphics on the CPU, so it keeps working
/// in the background with the phone locked (a live map view would not).
/// The map screen is built from cached Google map tiles (MapTileStore).
final class DashRenderer {
    static let size = CGSize(width: 526, height: 300)
    /// Background of the dark map style, used where a tile is still missing.
    static let mapBackground = UIColor(red: 0x1c / 255.0, green: 0x1c / 255.0, blue: 0x1e / 255.0, alpha: 1)
    static let lightMapBackground = UIColor(red: 0xf2 / 255.0, green: 0xf1 / 255.0, blue: 0xec / 255.0, alpha: 1)

    /// Route geometry is set once per route, not copied every frame.
    var routePoints: [CLLocationCoordinate2D] = []
    private let lock = NSLock()
    private var pool: CVPixelBufferPool?
    private let traffic: TrafficTileStore

    init(traffic: TrafficTileStore = .shared) {
        self.traffic = traffic
    }

    /// Smoothed map view (video frames only), so the map doesn't jump
    /// between north-up and heading-up or between zoom steps.
    private var viewHeading: Double?
    private var viewZoom: Double?

    func setRoute(_ points: [CLLocationCoordinate2D]) {
        lock.lock()
        routePoints = points
        lock.unlock()
    }

    // MARK: Output targets

    /// A video frame. Runs on the video queue.
    func makePixelBuffer(_ data: DashFrameData) -> CVPixelBuffer? {
        if pool == nil {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(Self.size.width),
                kCVPixelBufferHeightKey as String: Int(Self.size.height),
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            ]
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        guard let buffer else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer),
                                  width: Int(Self.size.width), height: Int(Self.size.height),
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        // Flip to UIKit's top-left origin.
        ctx.translateBy(x: 0, y: Self.size.height)
        ctx.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(ctx)
        draw(data, in: ctx, live: true)
        UIGraphicsPopContext()
        return buffer
    }

    /// The in-app preview: same picture, with the parts the dash hides dimmed.
    func makeImage(_ data: DashFrameData) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: Self.size, format: format).image { context in
            self.draw(data, in: context.cgContext, live: false)
            if !data.showGrid { self.dimHiddenParts(context.cgContext, margin: data.safeInset) }
        }
    }

    private func dimHiddenParts(_ ctx: CGContext, margin: Double) {
        let vp = DashViewport(margin: margin)
        let c = DashViewport.center
        ctx.saveGState()
        ctx.addRect(CGRect(origin: .zero, size: Self.size))
        ctx.addEllipse(in: CGRect(x: c.x - vp.radius, y: c.y - vp.radius, width: vp.radius * 2, height: vp.radius * 2))
        ctx.setFillColor(UIColor(white: 0, alpha: 0.6).cgColor)
        ctx.fillPath(using: .evenOdd)
        let b = DashViewport.bubble
        ctx.setFillColor(UIColor(white: 0.85, alpha: 0.35).cgColor)
        ctx.fillEllipse(in: CGRect(x: b.minX + 8, y: b.minY + 4, width: b.width - 16, height: b.width - 16))
        ctx.restoreGState()
    }

    // MARK: Drawing

    private func draw(_ d: DashFrameData, in ctx: CGContext, live: Bool) {
        let full = CGRect(origin: .zero, size: Self.size)
        UIColor.black.setFill()
        ctx.fill(full)

        let vp = DashViewport(margin: d.safeInset)
        if let code = d.iconTestCode {
            drawIconTest(code, name: d.iconTestName, vp: vp)
            return
        }
        switch d.briefScreen ?? d.screen {
        case .greeting: drawGreeting(d.greeting, vp: vp, ctx: ctx)
        case .navigation: drawNavigation(d, vp: vp, ctx: ctx)
        case .routeSketch: drawMap(d, vp: vp, ctx: ctx, live: live)
        case .stats: drawStats(d, vp: vp, ctx: ctx)
        case .images: drawImage(d, vp: vp, ctx: ctx)
        }
        // Drawn over the current screen (it used to replace it with black),
        // so the margin can be judged against the real map and text.
        if d.showGrid { drawGrid(ctx, viewport: vp, margin: d.safeInset) }
    }

    private func text(_ string: String, at point: CGPoint, size: CGFloat, weight: UIFont.Weight = .bold,
                      color: UIColor = .white, align: NSTextAlignment = .left, width: CGFloat = 400,
                      lines: Int = 1) {
        let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        let para = NSMutableParagraphStyle()
        para.alignment = align
        para.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: para]
        var origin = point
        if align == .center { origin.x -= width / 2 }
        if align == .right { origin.x -= width }
        let height = font.lineHeight * CGFloat(lines) + 2
        (string as NSString).draw(with: CGRect(x: origin.x, y: origin.y, width: width, height: height),
                                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                  attributes: attrs, context: nil)
    }

    /// Rounded dark backing for text drawn over the map.
    /// Dark box with square corners (arrival time, altitude).
    private func squareBox(_ rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.setFillColor(UIColor(white: 0, alpha: 0.8).cgColor)
        ctx.fill(rect)
        ctx.restoreGState()
    }

    private func panel(_ rect: CGRect, ctx: CGContext, alpha: CGFloat = 0.8) {
        ctx.saveGState()
        ctx.setFillColor(UIColor(white: 0, alpha: alpha).cgColor)
        ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: min(16, rect.height / 2)).cgPath)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func stat(_ value: String, _ label: String, x: CGFloat, y: CGFloat, width: CGFloat = 120,
                      color: UIColor = .white) {
        // Long values (a stop name) shrink to fit, kept on the same baseline area.
        let size = fitted(value, size: 26, width: width)
        text(value, at: CGPoint(x: x, y: y + (26 - size) * 0.6), size: size, color: color, align: .center, width: width)
        text(label, at: CGPoint(x: x, y: y + 30), size: 13, weight: .medium, color: .gray, align: .center, width: width)
    }

    // MARK: Turn-arrow screen

    /// Everything is stacked in the middle: the top corners are hidden by the
    /// bezel and the bottom-left by the dash's own turn bubble.
    private func drawNavigation(_ d: DashFrameData, vp: DashViewport, ctx: CGContext) {
        let cx = DashViewport.center.x
        // Lower rows start right of the dash's turn bubble.
        let lowerLeft = DashViewport.bubble.maxX + 6
        let lowerRight = vp.maxX(from: 190, to: 280)
        let lowerMid = (lowerLeft + lowerRight) / 2
        let lowerWidth = lowerRight - lowerLeft

        guard let nav = d.nav else {
            let top = vp.topY(forWidth: 300)
            text("No route", at: CGPoint(x: cx, y: top + 50), size: 34, align: .center, width: 300)
            text("Start navigation in Moto Deck", at: CGPoint(x: cx, y: top + 96), size: 18,
                 weight: .medium, color: .lightGray, align: .center, width: 300)
            return
        }

        let arrowSize: CGFloat = 104
        let arrowTop = vp.topY(forWidth: arrowSize) + 6
        let arrowBox = CGRect(x: cx - arrowSize / 2, y: arrowTop, width: arrowSize, height: arrowSize)
        drawManeuver(nav.arrived ? .arrive : nav.maneuver, in: arrowBox,
                     color: nav.offRoute ? .systemRed : .white, ctx: ctx)

        let distanceY = arrowBox.maxY + 8
        text(nav.arrived ? "Arrived" : Fmt.distance(nav.distanceToTurn), at: CGPoint(x: cx, y: distanceY),
             size: 44, align: .center, width: 2 * vp.halfWidth(atY: distanceY) - 20)

        let instruction = nav.offRoute ? "Off route – rerouting…" : nav.instruction
        text(instruction, at: CGPoint(x: lowerMid, y: distanceY + 56), size: 19, weight: .semibold,
             color: nav.offRoute ? .systemRed : UIColor(white: 0.85, alpha: 1),
             align: .center, width: lowerWidth, lines: 2)

        text("Arrive \(Fmt.clock(nav.eta))  ·  \(Fmt.distance(nav.remainingMeters))",
             at: CGPoint(x: lowerMid, y: min(270, distanceY + 112)), size: 16, weight: .semibold,
             color: d.accent, align: .center, width: lowerWidth)
    }

    // MARK: Map screen

    /// Target zoom: close in town, further out at speed, close near a turn.
    private static func targetZoom(speedKmh: Double, nav: NavSnapshot?) -> Double {
        let t = min(1, max(0, (speedKmh - 20) / 70))
        var zoom = 16.8 - 1.8 * t
        if let nav, !nav.arrived, nav.distanceToTurn < 250 { zoom = max(zoom, 16.4) }
        return zoom
    }

    /// Updates (live) or reads the smoothed heading and zoom.
    private func mapView(_ d: DashFrameData, live: Bool) -> (heading: Double, zoom: Double) {
        lock.lock()
        defer { lock.unlock() }
        // `course` is already steady at stops (HeadingFilter), so it is
        // followed at any speed, also when crawling in traffic.
        let moving = d.course >= 0
        var heading = viewHeading ?? (moving ? d.course : 0)
        var zoom = viewZoom ?? Self.targetZoom(speedKmh: d.speedKmh, nav: d.nav)
        guard live else { return (heading, zoom) }

        // Keep the last heading instead of snapping to north.
        if moving {
            var diff = (d.course - heading).truncatingRemainder(dividingBy: 360)
            if diff > 180 { diff -= 360 }
            if diff < -180 { diff += 360 }
            if abs(diff) > 2 { heading += diff * (abs(diff) > 60 ? 0.7 : 0.45) }
            heading = (heading + 360).truncatingRemainder(dividingBy: 360)
        }
        let target = Self.targetZoom(speedKmh: d.speedKmh, nav: d.nav)
        if abs(target - zoom) > 0.03 { zoom += (target - zoom) * 0.3 } else { zoom = target }
        viewHeading = heading
        viewZoom = zoom
        return (heading, zoom)
    }

    /// Map screen: Google tiles + route line, heading-up, rider below centre.
    private func drawMap(_ d: DashFrameData, vp: DashViewport, ctx: CGContext, live: Bool) {
        lock.lock()
        let route = routePoints
        lock.unlock()

        let full = CGRect(origin: .zero, size: Self.size)
        guard let here = d.location else {
            text("Waiting for GPS…", at: CGPoint(x: DashViewport.center.x, y: 120), size: 26,
                 align: .center, width: 300)
            return
        }

        let view = mapView(d, live: live)
        let tileZoom = view.zoom >= 15.4 ? 16 : 15
        let scale = CGFloat(pow(2, view.zoom - Double(tileZoom)))
        let anchor = CGPoint(x: DashViewport.center.x, y: 205)
        let heading = CGFloat(view.heading) * .pi / 180
        let center = MapTileStore.worldPixel(here, zoom: Double(tileZoom))

        // Screen position of a world pixel (tile zoom), heading-up.
        let cosH = cos(heading), sinH = sin(heading)
        func screen(_ w: CGPoint) -> CGPoint {
            let dx = (w.x - center.x) * scale, dy = (w.y - center.y) * scale
            return CGPoint(x: anchor.x + dx * cosH + dy * sinH, y: anchor.y - dx * sinH + dy * cosH)
        }

        // 1. Tiles (map colour underneath, so a missing tile isn't a black hole)
        let light = d.mapTheme == .light
        (light ? Self.lightMapBackground : Self.mapBackground).setFill()
        ctx.fill(full)
        ctx.saveGState()
        ctx.translateBy(x: anchor.x, y: anchor.y)
        ctx.rotate(by: -heading)
        ctx.scaleBy(x: scale, y: scale)
        ctx.interpolationQuality = .medium
        let reach = hypot(max(anchor.x, full.width - anchor.x), max(anchor.y, full.height - anchor.y)) / scale + 2
        let minX = Int(floor((center.x - reach) / 256)), maxX = Int(floor((center.x + reach) / 256))
        let minY = Int(floor((center.y - reach) / 256)), maxY = Int(floor((center.y + reach) / 256))
        for ty in minY...maxY {
            for tx in minX...maxX {
                // +0.5 px overlap hides hairline seams between rotated tiles.
                let dest = CGRect(x: CGFloat(tx * 256) - center.x, y: CGFloat(ty * 256) - center.y,
                                  width: 256.5, height: 256.5)
                drawTile(z: tileZoom, x: tx, y: ty, theme: d.mapTheme, in: dest)
            }
        }
        ctx.restoreGState()

        // 2. Route line
        let blue = UIColor(red: 0.25, green: 0.6, blue: 1.0, alpha: 1)
        let blueEdge = UIColor(red: 0.05, green: 0.2, blue: 0.45, alpha: 1)
        var pieces: [[CGPoint]] = []        // connected parts in the picture, world pixels
        if route.count > 1 {
            let path = UIBezierPath()
            var started = false
            let limit = reach * scale * 1.5
            for c in route {
                let w = MapTileStore.worldPixel(c, zoom: Double(tileZoom))
                let p = screen(w)
                if abs(p.x - anchor.x) > limit || abs(p.y - anchor.y) > limit {
                    started = false
                    continue
                }
                if started { path.addLine(to: p) } else { path.move(to: p); pieces.append([]); started = true }
                pieces[pieces.count - 1].append(w)
            }
            path.lineWidth = 12
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            blueEdge.setStroke()
            path.stroke()
            path.lineWidth = 8
            blue.setStroke()
            path.stroke()
        }

        // Traffic colours over the route line. Nothing here when they're
        // switched off, not loaded or too old.
        if d.showTraffic {
            // One zoom step closer than the map, drawn smaller: finer lines.
            let zoom = Int((view.zoom - 0.3).rounded(.up))
            let factor = CGFloat(pow(2, Double(zoom - tileZoom)))       // map → traffic world pixels
            let shrink = scale / factor
            let middle = CGPoint(x: center.x * factor, y: center.y * factor)
            let tiles = trafficTiles(zoom: zoom, center: middle, reach: reach * factor, in: full) { w in
                screen(CGPoint(x: w.x / factor, y: w.y / factor))
            }
            if !tiles.isEmpty {
                // Wider blue only where there are colours to frame.
                var frames: [(path: UIBezierPath, width: CGFloat)] = []
                for piece in pieces {
                    let line = piece.map { CGPoint(x: $0.x * factor, y: $0.y * factor) }
                    let runs = TrafficRoute.runs(line) { p in
                        let tx = Int(floor(p.x / 256)), ty = Int(floor(p.y / 256))
                        guard let tile = tiles[TrafficPlace(x: tx, y: ty)] else { return false }
                        return tile.isCovered(x: Int(p.x) - tx * 256, y: Int(p.y) - ty * 256)
                    }
                    for run in runs {
                        let path = UIBezierPath()
                        for (i, w) in run.points.enumerated() {
                            let p = screen(CGPoint(x: w.x / factor, y: w.y / factor))
                            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                        }
                        path.lineJoinStyle = .round
                        frames.append((path, min(20, max(8, run.half * 2 * shrink + 5))))
                    }
                }
                blueEdge.setStroke()
                for f in frames { f.path.lineWidth = f.width + 3; f.path.stroke() }
                blue.setStroke()
                for f in frames { f.path.lineWidth = f.width; f.path.stroke() }

                ctx.saveGState()
                ctx.translateBy(x: anchor.x, y: anchor.y)
                ctx.rotate(by: -heading)
                ctx.scaleBy(x: shrink, y: shrink)
                ctx.interpolationQuality = .medium
                // Always in the same order, so tile seams don't change between frames.
                for place in tiles.keys.sorted(by: { ($0.y, $0.x) < ($1.y, $1.x) }) {
                    tiles[place]?.image.draw(in: CGRect(x: CGFloat(place.x * 256) - middle.x,
                                                        y: CGFloat(place.y * 256) - middle.y, width: 256, height: 256))
                }
                ctx.restoreGState()
            }
        }

        if let fuel = d.fuelStation {
            drawFuelPin(at: screen(MapTileStore.worldPixel(fuel.coordinate, zoom: Double(tileZoom))), color: d.accent, ctx: ctx)
        }

        // 3. Rider marker
        let marker = UIBezierPath()
        marker.move(to: CGPoint(x: anchor.x, y: anchor.y - 17))
        marker.addLine(to: CGPoint(x: anchor.x + 13, y: anchor.y + 13))
        marker.addLine(to: CGPoint(x: anchor.x, y: anchor.y + 6))
        marker.addLine(to: CGPoint(x: anchor.x - 13, y: anchor.y + 13))
        marker.close()
        marker.lineWidth = 3
        UIColor.black.setStroke()
        marker.stroke()
        d.accent.setFill()
        marker.fill()

        // 4. Next turn on top (centred, clear of the bezel; compact so the
        //    route ahead stays visible). Speed isn't repeated: the dash shows
        //    it right below.
        if let nav = d.nav {
            let pillWidth: CGFloat = 212
            let top = vp.topY(forWidth: pillWidth)
            let pill = CGRect(x: DashViewport.center.x - pillWidth / 2, y: top, width: pillWidth, height: 56)
            panel(pill, ctx: ctx)
            let arrow = CGRect(x: pill.minX + 8, y: pill.minY + 7, width: 42, height: 42)
            drawManeuver(nav.arrived ? .arrive : nav.maneuver, in: arrow.insetBy(dx: 3, dy: 3),
                         color: nav.offRoute ? .systemRed : .white, ctx: ctx)
            let textX = arrow.maxX + 8
            let textWidth = pill.maxX - textX - 10
            text(nav.arrived ? "Arrived" : Fmt.distance(nav.distanceToTurn),
                 at: CGPoint(x: textX, y: pill.minY + 4), size: 24, width: textWidth)
            text(nav.offRoute ? "Rerouting…" : nav.instruction, at: CGPoint(x: textX, y: pill.minY + 35),
                 size: 12, weight: .semibold, color: nav.offRoute ? .systemRed : UIColor(white: 0.85, alpha: 1),
                 width: textWidth)
        }

        // 5. Bottom right, just above the dash's gold bar (owner's layout,
        //    2026-12-24): two separate square boxes, altitude on top of the
        //    arrival time. Small, so most of the map stays visible.
        let arriveBox = Self.arriveBox(vp)
        let altitudeBox = Self.altitudeBox(vp)
        let arrive = d.nav.map { $0.arrived ? nil : Fmt.clock($0.eta) } ?? nil
        let altitude = d.altitude.map(Self.altitudeText)
        if let arrive {
            squareBox(arriveBox, ctx: ctx)
            text("ARRIVE", at: CGPoint(x: arriveBox.minX + 7, y: arriveBox.minY + 9), size: 9,
                 weight: .semibold, color: .lightGray, width: 44)
            text(arrive, at: CGPoint(x: arriveBox.maxX - 6, y: arriveBox.minY + 4), size: 16,
                 align: .right, width: arriveBox.width - 50)
        }
        if let altitude {
            squareBox(altitudeBox, ctx: ctx)
            text(altitude, at: CGPoint(x: altitudeBox.maxX - 6, y: altitudeBox.minY + 4), size: 16,
                 weight: .semibold, align: .right, width: altitudeBox.width - 12)
        }

        // Low fuel: the nearest station, above those boxes.
        if let fuel = d.fuelStation {
            let bottom: CGFloat = altitude != nil ? altitudeBox.minY - Self.boxGap
                : (arrive != nil ? arriveBox.minY - Self.boxGap : Self.boxBottom)
            // Relative to the map, so the arrow and the map always agree.
            // Right at the station the direction means nothing.
            let direction: Double? = fuel.meters < 30 ? nil : Geo.bearing(from: here, to: fuel.coordinate) - view.heading
            drawFuelBox(fuel, direction: direction, rangeKm: d.fuelRangeKm, bottom: bottom, right: altitudeBox.maxX,
                        accent: d.accent, ctx: ctx)
        }

        // 6. Google attribution (required – keep it visible), bottom, between
        //    the dash's turn bubble (left) and the boxes (right).
        let attrRight = (arrive != nil || altitude != nil || d.fuelStation != nil ? arriveBox.minX : vp.maxX(from: 250, to: 282)) - 8
        let attrWidth = attrRight - DashViewport.bubble.maxX - 10
        text("Google", at: CGPoint(x: attrRight, y: 256), size: 13, weight: .semibold,
             color: UIColor(white: light ? 0.25 : 0.9, alpha: 1), align: .right, width: attrWidth)
        text(MapTileStore.shared.attribution, at: CGPoint(x: attrRight, y: 274), size: 9,
             weight: .regular, color: UIColor(white: light ? 0.3 : 0.75, alpha: 1), align: .right, width: attrWidth)
    }

    private struct TrafficPlace: Hashable {
        var x: Int
        var y: Int
    }

    /// Fresh traffic tiles inside the picture (only those are asked for).
    /// `center` and `reach` in world pixels at `zoom`.
    private func trafficTiles(zoom: Int, center: CGPoint, reach: CGFloat, in full: CGRect,
                              screen: (CGPoint) -> CGPoint) -> [TrafficPlace: TrafficTile] {
        let n = 1 << zoom
        let minX = Int(floor((center.x - reach) / 256)), maxX = Int(floor((center.x + reach) / 256))
        let minY = max(0, Int(floor((center.y - reach) / 256))), maxY = min(n - 1, Int(floor((center.y + reach) / 256)))
        guard minX <= maxX, minY <= maxY else { return [:] }
        var places: [(place: TrafficPlace, key: TrafficTileStore.Key)] = []
        for ty in minY...maxY {
            for tx in minX...maxX {
                let left = CGFloat(tx * 256), top = CGFloat(ty * 256)
                let corners = [CGPoint(x: left, y: top), CGPoint(x: left + 256, y: top),
                               CGPoint(x: left, y: top + 256), CGPoint(x: left + 256, y: top + 256)].map(screen)
                let xs = corners.map(\.x), ys = corners.map(\.y)
                guard xs.min()! < full.maxX, xs.max()! > 0, ys.min()! < full.maxY, ys.max()! > 0 else { continue }
                places.append((TrafficPlace(x: tx, y: ty), TrafficTileStore.Key(z: zoom, x: (tx % n + n) % n, y: ty)))
            }
        }
        let ready = traffic.tiles(places.map(\.key))
        var found: [TrafficPlace: TrafficTile] = [:]
        for item in places { if let tile = ready[item.key] { found[item.place] = tile } }
        return found
    }

    /// Box size and spacing for the arrival time and altitude boxes.
    private static let boxWidth: CGFloat = 124, boxHeight: CGFloat = 26, boxGap: CGFloat = 4
    private static let boxBottom: CGFloat = 296

    /// Arrival time: bottom right, ending just above the dash's gold bar.
    static func arriveBox(_ vp: DashViewport) -> CGRect {
        box(bottom: boxBottom, vp)
    }

    /// Altitude: a separate box right on top of the arrival box.
    static func altitudeBox(_ vp: DashViewport) -> CGRect {
        box(bottom: boxBottom - boxHeight - boxGap, vp)
    }

    private static func box(bottom: CGFloat, _ vp: DashViewport) -> CGRect {
        let right: CGFloat = vp.maxX(from: bottom - boxHeight, to: bottom) - 2
        return CGRect(x: right - boxWidth, y: bottom - boxHeight, width: boxWidth, height: boxHeight)
    }

    /// "▲ 1,334 m" – whole metres, grouped like the rest of the app.
    static func altitudeText(_ metres: Double) -> String {
        let rounded: Int = Int(metres.rounded())
        return "▲ " + rounded.formatted() + " m"
    }

    /// Draws one map tile in tile-zoom world units. A tile that hasn't
    /// downloaded yet is stood in for by the other zoom level's tiles.
    private func drawTile(z: Int, x: Int, y: Int, theme: MapTheme, in dest: CGRect) {
        let n = 1 << z
        guard y >= 0 && y < n else { return }
        let wx = (x % n + n) % n
        let store = MapTileStore.shared
        if let tile = store.tile(MapTileStore.Key(z: z, x: wx, y: y, theme: theme)) {
            tile.draw(in: dest)
            return
        }
        if z == 16 {
            // Quarter of the zoom-15 parent, enlarged.
            guard let parent = store.tile(MapTileStore.Key(z: 15, x: wx / 2, y: y / 2, theme: theme), download: false),
                  let cg = parent.cgImage else { return }
            let half = CGFloat(cg.width) / 2
            let crop = CGRect(x: CGFloat(wx % 2) * half, y: CGFloat(y % 2) * half, width: half, height: half)
            if let part = cg.cropping(to: crop) { UIImage(cgImage: part).draw(in: dest) }
        } else if z == 15 {
            // Four zoom-16 children, shrunk.
            let w = (dest.width - 0.5) / 2
            for cy in 0..<2 {
                for cx in 0..<2 {
                    let key = MapTileStore.Key(z: 16, x: wx * 2 + cx, y: y * 2 + cy, theme: theme)
                    guard let child = store.tile(key, download: false) else { continue }
                    child.draw(in: CGRect(x: dest.minX + CGFloat(cx) * w, y: dest.minY + CGFloat(cy) * w,
                                          width: w + 0.5, height: w + 0.5))
                }
            }
        }
    }

    // MARK: Nearest fuel station (on the map screen)

    private func drawFuelPin(at point: CGPoint, color: UIColor, ctx: CGContext) {
        guard CGRect(origin: .zero, size: Self.size).insetBy(dx: -16, dy: -16).contains(point) else { return }
        let circle = CGRect(x: point.x - 14, y: point.y - 14, width: 28, height: 28)
        ctx.saveGState()
        ctx.setFillColor(UIColor.black.cgColor)
        ctx.fillEllipse(in: circle.insetBy(dx: -2, dy: -2))
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: circle)
        ctx.restoreGState()
        drawSymbol("fuelpump.fill", in: circle.insetBy(dx: 6, dy: 6), color: .black)
    }

    /// `direction` in degrees: 0 = ahead (up), 90 = right, 180 = behind.
    private func drawFuelBox(_ fuel: FuelFinder.Nearest, direction: Double?, rangeKm: Int?, bottom: CGFloat, right: CGFloat,
                             accent: UIColor, ctx: CGContext) {
        let height: CGFloat = rangeKm == nil ? 28 : 46
        let box = CGRect(x: right - Self.boxWidth, y: bottom - height, width: Self.boxWidth, height: height)
        squareBox(box, ctx: ctx)
        ctx.saveGState()
        ctx.setFillColor(accent.cgColor)
        ctx.fill(CGRect(x: box.minX, y: box.minY, width: 3, height: box.height))
        ctx.restoreGState()
        drawSymbol("fuelpump.fill", in: CGRect(x: box.minX + 9, y: box.minY + 6, width: 18, height: 18), color: accent)
        // Both lines start at the same point next to the pump; the arrow has
        // its own place at the right edge (owner's choice, 2026-12-31).
        let textX: CGFloat = box.minX + 33
        let distance = Fmt.distance(fuel.meters)
        text(distance, at: CGPoint(x: textX, y: box.minY + 4), size: fitted(distance, size: 17, width: 68),
             color: accent, width: 70)
        if let direction {
            drawDirectionArrow(at: CGPoint(x: box.maxX - 13, y: box.minY + 15), degrees: direction,
                               color: UIColor(red: 1, green: 0.87, blue: 0.1, alpha: 1), ctx: ctx)
        }
        if let rangeKm {
            text("Range \(rangeKm) km", at: CGPoint(x: textX, y: box.minY + 26), size: 12,
                 weight: .semibold, color: .lightGray, width: 88)
        }
    }

    /// Small arrowhead pointing up at 0 degrees, turning clockwise.
    private func drawDirectionArrow(at center: CGPoint, degrees: Double, color: UIColor, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: CGFloat(degrees) * .pi / 180)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 0, y: -8))
        ctx.addLine(to: CGPoint(x: 6.5, y: 7))
        ctx.addLine(to: CGPoint(x: 0, y: 3.5))
        ctx.addLine(to: CGPoint(x: -6.5, y: 7))
        ctx.closePath()
        ctx.setFillColor(color.cgColor)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawSymbol(_ name: String, in box: CGRect, color: UIColor) {
        let config = UIImage.SymbolConfiguration(pointSize: 40, weight: .bold)
        guard let symbol = UIImage(systemName: name, withConfiguration: config)?
            .withTintColor(color, renderingMode: .alwaysOriginal), symbol.size.width > 0, symbol.size.height > 0 else { return }
        let scale: CGFloat = min(box.width / symbol.size.width, box.height / symbol.size.height)
        let w: CGFloat = symbol.size.width * scale
        let h: CGFloat = symbol.size.height * scale
        symbol.draw(in: CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h))
    }

    // MARK: Greeting screen

    /// Two lines above the dash's turn bubble, over the rider's picture.
    private func drawGreeting(_ g: DashGreeting, vp: DashViewport, ctx: CGContext) {
        let full = CGRect(origin: .zero, size: Self.size)
        if let image = g.image {
            image.draw(in: full)
        }
        if g.overlayOpacity > 0 {
            ctx.saveGState()
            ctx.setFillColor(g.overlay.withAlphaComponent(CGFloat(g.overlayOpacity)).cgColor)
            ctx.fill(full)
            ctx.restoreGState()
        }
        let cx = DashViewport.center.x
        let hasBoth = !g.line.isEmpty && !g.name.isEmpty
        if !g.line.isEmpty {
            let size: CGFloat = hasBoth ? 26 : 44
            let y: CGFloat = hasBoth ? 50 : 72
            greetingText(g.line, centerX: cx, y: y, size: size, width: 2 * vp.halfWidth(atY: y) - 30, outline: g.outline, ctx: ctx)
        }
        if !g.name.isEmpty {
            let y: CGFloat = hasBoth ? 84 : 72
            greetingText(g.name, centerX: cx, y: y, size: 54, width: 2 * vp.halfWidth(atY: y) - 30, outline: g.outline, ctx: ctx)
        }
    }

    /// One centred line, shrunk to fit, with an optional black outline drawn
    /// behind the letters so they keep their full weight.
    private func greetingText(_ string: String, centerX: CGFloat, y: CGFloat, size: CGFloat, width: CGFloat, outline: Bool,
                              ctx: CGContext) {
        let fit = fitted(string, size: size, width: width)
        let font = UIFont.monospacedDigitSystemFont(ofSize: fit, weight: .bold)
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byTruncatingTail
        let top: CGFloat = y + (size - fit) * 0.6
        let box = CGRect(x: centerX - width / 2, y: top, width: width, height: font.lineHeight + 2)
        let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: para, .foregroundColor: UIColor.white]
        if outline {
            // Width in % of the font size: about 3 px each side.
            let percent: CGFloat = 600 / max(12, fit)
            var stroke = attrs
            stroke[.strokeColor] = UIColor.black
            stroke[.strokeWidth] = percent
            ctx.saveGState()
            ctx.setLineJoin(.round)     // no spikes at sharp corners
            (string as NSString).draw(with: box, options: options, attributes: stroke, context: nil)
            ctx.restoreGState()
        }
        attrs[.foregroundColor] = UIColor.white
        (string as NSString).draw(with: box, options: options, attributes: attrs, context: nil)
    }

    // MARK: Stats screen

    /// Ride stats: one big item on top, then up to 6 small ones – three in
    /// a row above the dash's turn bubble, up to three more to its right.
    /// The rider picks the items (Himalayan dash → Ride stats options).
    private func drawStats(_ d: DashFrameData, vp: DashViewport, ctx: CGContext) {
        let cx = DashViewport.center.x
        let top = vp.topY(forWidth: 160)
        let big = d.statsBig.display(d)
        let bigWidth: CGFloat = 300
        text(big.value, at: CGPoint(x: cx, y: top - 6), size: fitted(big.value, size: 72, width: bigWidth),
             color: d.accent, align: .center, width: bigWidth)
        text(big.label, at: CGPoint(x: cx, y: top + 74), size: 14, weight: .medium,
             color: .gray, align: .center, width: 200)

        let items = Array(d.statsSmall.prefix(6))
        let row1Items = Array(items.prefix(3))
        let row2Items = Array(items.dropFirst(3))

        // Row 1 sits above the dash's turn bubble, row 2 to its right.
        let row1 = min(top + 104, DashViewport.bubble.minY - 50)
        let row1Left = cx - vp.halfWidth(atY: row1) + 8
        let row1Right = vp.maxX(from: row1, to: row1 + 48) - 8
        drawStatRow(row1Items, d: d, left: row1Left, right: row1Right, y: row1)

        let row2 = row1 + 62
        let row2Left = DashViewport.bubble.maxX + 6
        let row2Right = vp.maxX(from: row2, to: row2 + 48) - 8
        drawStatRow(row2Items, d: d, left: row2Left, right: row2Right, y: row2)
    }

    private func drawStatRow(_ items: [DashStat], d: DashFrameData, left: CGFloat, right: CGFloat, y: CGFloat) {
        guard !items.isEmpty else { return }
        let column: CGFloat = (right - left) / CGFloat(items.count)
        for (i, item) in items.enumerated() {
            let shown = item.display(d)
            let x: CGFloat = left + column * (CGFloat(i) + 0.5)
            stat(shown.value, shown.label, x: x, y: y, width: column - 14)
        }
    }

    /// Largest font size up to `size` that fits `string` in `width`.
    private func fitted(_ string: String, size: CGFloat, width: CGFloat, weight: UIFont.Weight = .bold) -> CGFloat {
        let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        let measured: CGFloat = (string as NSString).size(withAttributes: [.font: font]).width
        guard measured > width, measured > 0 else { return size }
        return max(12, floor(size * width / measured))
    }

    // MARK: Images screen

    /// The picture fills the whole frame (cropped, not letterboxed), so the
    /// round screen has no black edges.
    private func drawImage(_ d: DashFrameData, vp: DashViewport, ctx: CGContext) {
        let full = CGRect(origin: .zero, size: Self.size)
        guard let image = d.image, image.size.width > 0, image.size.height > 0 else {
            text("No images yet", at: CGPoint(x: DashViewport.center.x, y: 110), size: 28, align: .center, width: 340)
            text("Add some in Moto Deck → Dash", at: CGPoint(x: DashViewport.center.x, y: 150), size: 18,
                 weight: .medium, color: .gray, align: .center, width: 340)
            return
        }
        let scale = max(full.width / image.size.width, full.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(x: full.midX - size.width / 2, y: full.midY - size.height / 2,
                              width: size.width, height: size.height))
        if !d.imageCaption.isEmpty {
            drawCaption(d.imageCaption, place: d.captionPlace, vp: vp, ctx: ctx)
        }
    }

    /// Caption at the rider's chosen place: a square-cornered dark box just
    /// around the text (padding 12 × 6).
    private func drawCaption(_ caption: String, place: CaptionPlace, vp: DashViewport, ctx: CGContext) {
        let size: CGFloat = 19
        let padX: CGFloat = 12, padY: CGFloat = 6
        let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: .bold)
        let measured: CGFloat = ceil((caption as NSString).size(withAttributes: [.font: font]).width)
        let boxHeight: CGFloat = ceil(font.lineHeight) + padY * 2
        let textWidth: CGFloat = min(measured, place.maxWidth(vp, height: boxHeight) - padX * 2)
        let box = place.box(width: textWidth + padX * 2, height: boxHeight, vp)
        ctx.saveGState()
        ctx.setFillColor(UIColor(white: 0, alpha: 0.6).cgColor)
        ctx.fill(box)
        ctx.restoreGState()
        text(caption, at: CGPoint(x: box.midX, y: box.minY + padY - 1), size: size, align: .center, width: textWidth + 2)
    }

    /// Draws a big turn arrow inside `box`.
    func drawManeuver(_ m: Maneuver, in box: CGRect, color: UIColor, ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        color.setStroke()
        color.setFill()
        let lw: CGFloat = box.width * 0.11
        let cx = box.midX
        let bottom = CGPoint(x: cx, y: box.maxY)
        let mid = CGPoint(x: cx, y: box.midY + box.height * 0.08)

        if m == .arrive {
            // Destination flag
            let pole = UIBezierPath()
            pole.move(to: CGPoint(x: box.minX + box.width * 0.3, y: box.maxY))
            pole.addLine(to: CGPoint(x: box.minX + box.width * 0.3, y: box.minY + 8))
            pole.lineWidth = lw * 0.6
            pole.lineCapStyle = .round
            pole.stroke()
            let flag = UIBezierPath()
            flag.move(to: CGPoint(x: box.minX + box.width * 0.3, y: box.minY + 8))
            flag.addLine(to: CGPoint(x: box.maxX - 8, y: box.minY + box.height * 0.25))
            flag.addLine(to: CGPoint(x: box.minX + box.width * 0.3, y: box.minY + box.height * 0.45))
            flag.close()
            flag.fill()
            return
        }

        let path = UIBezierPath()
        path.lineWidth = lw
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: bottom)

        var tip: CGPoint
        var dir: CGVector

        if m.isUTurn {
            let sign: CGFloat = m == .uturnLeft ? -1 : 1
            let r = box.width * 0.22
            let top = CGPoint(x: cx, y: box.minY + r + lw)
            path.addLine(to: top)
            path.addArc(withCenter: CGPoint(x: cx + sign * r, y: top.y), radius: r,
                        startAngle: sign > 0 ? .pi : 0, endAngle: sign > 0 ? 0 : .pi, clockwise: sign > 0)
            tip = CGPoint(x: cx + sign * 2 * r, y: box.midY + box.height * 0.1)
            path.addLine(to: tip)
            dir = CGVector(dx: 0, dy: 1)
            path.stroke()
        } else if m.isRoundabout {
            let r = box.width * 0.18
            let center = CGPoint(x: cx, y: box.midY)
            let ring = UIBezierPath(arcCenter: center, radius: r, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
            ring.lineWidth = lw * 0.6
            ring.stroke()
            path.addLine(to: CGPoint(x: cx, y: center.y + r))
            path.stroke()
            let a = CGFloat(m.angle) * .pi / 180
            let start = CGPoint(x: center.x + sin(a) * r, y: center.y - cos(a) * r)
            tip = CGPoint(x: center.x + sin(a) * box.width * 0.42, y: center.y - cos(a) * box.width * 0.42)
            let exitPath = UIBezierPath()
            exitPath.lineWidth = lw
            exitPath.lineCapStyle = .round
            exitPath.move(to: start)
            exitPath.addLine(to: tip)
            exitPath.stroke()
            dir = CGVector(dx: sin(a), dy: -cos(a))
        } else {
            let a = CGFloat(m.angle) * .pi / 180
            let len = box.height * 0.42
            path.addLine(to: mid)
            if abs(a) < 0.01 {
                tip = CGPoint(x: cx, y: box.minY + lw * 1.6)
                path.addLine(to: tip)
                dir = CGVector(dx: 0, dy: -1)
            } else {
                tip = CGPoint(x: mid.x + sin(a) * len, y: mid.y - cos(a) * len)
                let control = CGPoint(x: mid.x, y: mid.y - len * 0.45)
                path.addQuadCurve(to: tip, controlPoint: control)
                let dx = tip.x - control.x, dy = tip.y - control.y
                let n = max(0.001, (dx * dx + dy * dy).squareRoot())
                dir = CGVector(dx: dx / n, dy: dy / n)
            }
            path.stroke()
        }

        // Arrow head
        let head = lw * 2.1
        let p1 = CGPoint(x: tip.x + dir.dx * head * 0.9, y: tip.y + dir.dy * head * 0.9)
        let perp = CGVector(dx: -dir.dy, dy: dir.dx)
        let p2 = CGPoint(x: tip.x + perp.dx * head, y: tip.y + perp.dy * head)
        let p3 = CGPoint(x: tip.x - perp.dx * head, y: tip.y - perp.dy * head)
        let tri = UIBezierPath()
        tri.move(to: p1)
        tri.addLine(to: p2)
        tri.addLine(to: p3)
        tri.close()
        tri.fill()
    }

    // MARK: Alignment grid

    /// 25 px grid, the circle RideDeck treats as visible (green) and where the
    /// dash's own turn bubble sits (red). If the green circle doesn't match
    /// the screen edge on the bike, change the safe-area margin.
    private func drawIconTest(_ code: Int, name: String?, vp: DashViewport) {
        let c = DashViewport.center
        if let name {
            text("TURN ICON CHECK", at: CGPoint(x: c.x, y: vp.topY(forWidth: 300) + 6), size: 20,
                 color: .orange, align: .center, width: 300)
            text(name, at: CGPoint(x: c.x + 50, y: 85), size: 44, align: .center, width: 340, lines: 2)
            text(String(format: "code 0x%02X", code), at: CGPoint(x: c.x + 50, y: 190), size: 26, weight: .semibold,
                 color: .lightGray, align: .center, width: 330)
            text("← should match this", at: CGPoint(x: 172, y: 240), size: 17, weight: .medium,
                 color: .orange, width: 300)
        }
    }

    private func drawGrid(_ ctx: CGContext, viewport vp: DashViewport, margin: Double) {
        let w = Self.size.width, h = Self.size.height
        ctx.setStrokeColor(UIColor(white: 0.6, alpha: 0.45).cgColor)
        ctx.setLineWidth(1)
        var x: CGFloat = 0
        while x <= w { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: h)); x += 25 }
        var y: CGFloat = 0
        while y <= h { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: w, y: y)); y += 25 }
        ctx.strokePath()

        let c = DashViewport.center
        ctx.setStrokeColor(UIColor.green.cgColor)
        ctx.setLineWidth(3)
        ctx.strokeEllipse(in: CGRect(x: c.x - vp.radius, y: c.y - vp.radius, width: vp.radius * 2, height: vp.radius * 2))
        ctx.setStrokeColor(UIColor.red.cgColor)
        ctx.stroke(DashViewport.bubble.insetBy(dx: 2, dy: 2))

        ctx.setFillColor(UIColor(white: 0, alpha: 0.6).cgColor)
        ctx.fill(CGRect(x: c.x - 150, y: 66, width: 300, height: 52))
        ctx.fill(CGRect(x: 210, y: 196, width: 240, height: 24))
        text("Green circle = visible area", at: CGPoint(x: c.x, y: 70), size: 18, align: .center, width: 340)
        text("margin \(Int(margin)) px", at: CGPoint(x: c.x, y: 96), size: 15, weight: .medium,
             color: .lightGray, align: .center, width: 340)
        text("Red = dash turn bubble", at: CGPoint(x: 330, y: 200), size: 15, weight: .medium,
             color: .red, align: .center, width: 300)
    }
}
