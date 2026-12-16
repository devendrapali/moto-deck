import UIKit
import CoreLocation
import CoreVideo

enum DashScreen: Int, CaseIterable, Identifiable {
    case navigation, routeSketch, stats, images
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .navigation: return "Turn arrow"
        case .routeSketch: return "Route sketch"
        case .stats: return "Ride stats"
        case .images: return "My images"
        }
    }

    var symbol: String {
        switch self {
        case .navigation: return "arrow.turn.up.right"
        case .routeSketch: return "point.topleft.down.to.point.bottomright.curvepath"
        case .stats: return "speedometer"
        case .images: return "photo.on.rectangle"
        }
    }
}

/// Everything the dash needs to draw one frame.
struct DashFrameData {
    var screen: DashScreen = .navigation
    var speedKmh: Double = 0
    var tripKm: Double = 0
    var rideSeconds: Double = 0
    var averageKmh: Double = 0
    var phoneBattery: Int = 100
    var nav: NavSnapshot?
    var location: CLLocationCoordinate2D?
    var course: Double = -1
    var image: UIImage?
    var imageCaption: String = ""
    var safeInset: Double = 14
    var showGrid = false
    var accent = UIColor(red: 1.0, green: 0.55, blue: 0.1, alpha: 1)
}

/// Draws dash frames with plain CoreGraphics (cheap enough for 4 fps
/// in the background, unlike a live map view).
final class DashRenderer {
    static let size = CGSize(width: 526, height: 300)

    /// Route geometry is set once per route, not copied every frame.
    var routePoints: [CLLocationCoordinate2D] = []
    private let lock = NSLock()
    private var pool: CVPixelBufferPool?

    func setRoute(_ points: [CLLocationCoordinate2D]) {
        lock.lock()
        routePoints = points
        lock.unlock()
    }

    // MARK: Output targets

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
        draw(data, in: ctx)
        UIGraphicsPopContext()
        return buffer
    }

    func makeImage(_ data: DashFrameData) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: Self.size, format: format).image { context in
            self.draw(data, in: context.cgContext)
        }
    }

    // MARK: Drawing

    private func draw(_ d: DashFrameData, in ctx: CGContext) {
        let full = CGRect(origin: .zero, size: Self.size)
        UIColor.black.setFill()
        ctx.fill(full)

        if d.showGrid {
            drawGrid(ctx, inset: d.safeInset)
            return
        }

        let rect = full.insetBy(dx: d.safeInset, dy: d.safeInset * 0.6)
        switch d.screen {
        case .navigation: drawNavigation(d, rect: rect, ctx: ctx)
        case .routeSketch: drawSketch(d, rect: rect, ctx: ctx)
        case .stats: drawStats(d, rect: rect, ctx: ctx)
        case .images: drawImage(d, rect: full, ctx: ctx)
        }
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

    private func drawNavigation(_ d: DashFrameData, rect: CGRect, ctx: CGContext) {
        guard let nav = d.nav else {
            text("No route", at: CGPoint(x: rect.midX, y: rect.midY - 60), size: 34, align: .center, width: rect.width)
            text("Start navigation in RideDeck", at: CGPoint(x: rect.midX, y: rect.midY - 14), size: 18,
                 weight: .medium, color: .lightGray, align: .center, width: rect.width)
            text("\(Int(d.speedKmh.rounded())) km/h", at: CGPoint(x: rect.midX, y: rect.midY + 30), size: 30,
                 color: d.accent, align: .center, width: rect.width)
            return
        }

        let arrowBox = CGRect(x: rect.minX + 10, y: rect.minY + 10, width: 170, height: 170)
        drawManeuver(nav.arrived ? .arrive : nav.maneuver, in: arrowBox, color: nav.offRoute ? .systemRed : .white, ctx: ctx)

        let right = CGRect(x: arrowBox.maxX + 16, y: rect.minY + 14, width: rect.maxX - arrowBox.maxX - 20, height: 170)
        text(nav.arrived ? "Arrived" : Fmt.distance(nav.distanceToTurn), at: CGPoint(x: right.minX, y: right.minY),
             size: 54, width: right.width)
        let instruction = nav.offRoute ? "Off route – rerouting…" : nav.instruction
        text(instruction, at: CGPoint(x: right.minX, y: right.minY + 70), size: 22, weight: .semibold,
             color: nav.offRoute ? .systemRed : UIColor(white: 0.85, alpha: 1), width: right.width, lines: 3)

        // bottom strip
        let y = rect.maxY - 52
        ctx.setFillColor(UIColor(white: 0.12, alpha: 1).cgColor)
        ctx.fill(CGRect(x: rect.minX, y: y - 6, width: rect.width, height: 58))
        let col = rect.width / 3
        stat("\(Int(d.speedKmh.rounded()))", "km/h", x: rect.minX + col * 0.5, y: y, color: d.accent)
        stat(Fmt.distance(nav.remainingMeters), "left", x: rect.minX + col * 1.5, y: y)
        stat(Fmt.clock(nav.eta), "arrive", x: rect.minX + col * 2.5, y: y)
    }

    private func stat(_ value: String, _ label: String, x: CGFloat, y: CGFloat, color: UIColor = .white) {
        text(value, at: CGPoint(x: x, y: y), size: 26, color: color, align: .center, width: 170)
        text(label, at: CGPoint(x: x, y: y + 30), size: 13, weight: .medium, color: .gray, align: .center, width: 170)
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

    private func drawSketch(_ d: DashFrameData, rect: CGRect, ctx: CGContext) {
        lock.lock()
        let route = routePoints
        lock.unlock()

        guard let here = d.location else {
            text("Waiting for GPS…", at: CGPoint(x: rect.midX, y: rect.midY - 16), size: 26,
                 align: .center, width: rect.width)
            return
        }

        // Zoom so the next turn fits; between 300 m and 3 km across.
        let span = min(3000, max(300, (d.nav?.distanceToTurn ?? 800) * 2.4))
        let scale = rect.height / CGFloat(span)
        let anchor = CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.68)
        let rotation = d.course >= 0 && d.speedKmh > 5 ? CGFloat(d.course) * .pi / 180 : 0

        let rot = Double(rotation)
        let k = Double(scale)
        func screen(_ c: CLLocationCoordinate2D) -> CGPoint {
            let p = Geo.project(c, origin: here)                     // metres, y north
            let x = p.x * cos(rot) - p.y * sin(rot)
            let y = p.x * sin(rot) + p.y * cos(rot)
            return CGPoint(x: Double(anchor.x) + x * k, y: Double(anchor.y) - y * k)
        }

        if route.count > 1 {
            let path = UIBezierPath()
            var started = false
            let limit = span * 2
            for c in route {
                let p = Geo.project(c, origin: here)
                if abs(p.x) > limit || abs(p.y) > limit { started = false; continue }
                let s = screen(c)
                if started { path.addLine(to: s) } else { path.move(to: s); started = true }
            }
            path.lineWidth = 12
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            UIColor(white: 0.25, alpha: 1).setStroke()
            path.stroke()
            path.lineWidth = 7
            d.accent.setStroke()
            path.stroke()
        } else {
            text("No route – showing heading", at: CGPoint(x: rect.midX, y: rect.minY + 8), size: 16,
                 weight: .medium, color: .gray, align: .center, width: rect.width)
        }

        // Rider marker
        let marker = UIBezierPath()
        marker.move(to: CGPoint(x: anchor.x, y: anchor.y - 16))
        marker.addLine(to: CGPoint(x: anchor.x + 12, y: anchor.y + 12))
        marker.addLine(to: CGPoint(x: anchor.x, y: anchor.y + 5))
        marker.addLine(to: CGPoint(x: anchor.x - 12, y: anchor.y + 12))
        marker.close()
        UIColor.white.setFill()
        marker.fill()

        // Corner info
        if let nav = d.nav {
            let box = CGRect(x: rect.minX, y: rect.minY, width: 70, height: 70)
            ctx.setFillColor(UIColor(white: 0, alpha: 0.65).cgColor)
            ctx.fill(CGRect(x: rect.minX - 4, y: rect.minY - 4, width: 200, height: 82))
            drawManeuver(nav.arrived ? .arrive : nav.maneuver, in: box.insetBy(dx: 8, dy: 8), color: .white, ctx: ctx)
            text(Fmt.distance(nav.distanceToTurn), at: CGPoint(x: box.maxX + 4, y: rect.minY + 14), size: 28, width: 120)
        }
        text("\(Int(d.speedKmh.rounded()))", at: CGPoint(x: rect.maxX, y: rect.maxY - 46), size: 36,
             color: d.accent, align: .right, width: 120)
        text("km/h", at: CGPoint(x: rect.maxX, y: rect.maxY - 8), size: 12, weight: .medium,
             color: .gray, align: .right, width: 120)
    }

    private func drawStats(_ d: DashFrameData, rect: CGRect, ctx: CGContext) {
        text("\(Int(d.speedKmh.rounded()))", at: CGPoint(x: rect.midX, y: rect.minY + 4), size: 96,
             color: d.accent, align: .center, width: rect.width)
        text("km/h", at: CGPoint(x: rect.midX, y: rect.minY + 112), size: 16, weight: .medium,
             color: .gray, align: .center, width: rect.width)
        let y = rect.maxY - 70
        let col = rect.width / 4
        stat(String(format: "%.1f", d.tripKm), "trip km", x: rect.minX + col * 0.5, y: y)
        stat(Fmt.duration(d.rideSeconds), "ride time", x: rect.minX + col * 1.5, y: y)
        stat(String(format: "%.0f", d.averageKmh), "avg km/h", x: rect.minX + col * 2.5, y: y)
        stat(Fmt.clock(Date()), "\(d.phoneBattery)% phone", x: rect.minX + col * 3.5, y: y)
    }

    private func drawImage(_ d: DashFrameData, rect: CGRect, ctx: CGContext) {
        guard let image = d.image, image.size.width > 0, image.size.height > 0 else {
            text("No images yet", at: CGPoint(x: rect.midX, y: rect.midY - 30), size: 28, align: .center, width: rect.width)
            text("Add some in RideDeck → Dash", at: CGPoint(x: rect.midX, y: rect.midY + 8), size: 18,
                 weight: .medium, color: .gray, align: .center, width: rect.width)
            return
        }
        let scale = min(rect.width / image.size.width, rect.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                              width: size.width, height: size.height))
        if !d.imageCaption.isEmpty {
            ctx.setFillColor(UIColor(white: 0, alpha: 0.55).cgColor)
            ctx.fill(CGRect(x: 0, y: rect.maxY - 40, width: rect.width, height: 40))
            text(d.imageCaption, at: CGPoint(x: rect.midX, y: rect.maxY - 34), size: 20,
                 align: .center, width: rect.width - 40)
        }
    }

    private func drawGrid(_ ctx: CGContext, inset: Double) {
        let w = Self.size.width, h = Self.size.height
        ctx.setStrokeColor(UIColor(white: 0.35, alpha: 1).cgColor)
        ctx.setLineWidth(1)
        var x: CGFloat = 0
        while x <= w { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: h)); x += 25 }
        var y: CGFloat = 0
        while y <= h { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: w, y: y)); y += 25 }
        ctx.strokePath()
        ctx.setStrokeColor(UIColor.orange.cgColor)
        ctx.setLineWidth(2)
        for r in stride(from: CGFloat(50), through: 300, by: 50) {
            ctx.strokeEllipse(in: CGRect(x: w / 2 - r, y: h / 2 - r, width: r * 2, height: r * 2))
        }
        ctx.setStrokeColor(UIColor.green.cgColor)
        ctx.setLineWidth(3)
        ctx.stroke(CGRect(origin: .zero, size: Self.size).insetBy(dx: inset, dy: inset * 0.6))
        text("Green box = safe area (\(Int(inset)))", at: CGPoint(x: w / 2, y: h / 2 - 12), size: 18,
             align: .center, width: 400)
    }
}
