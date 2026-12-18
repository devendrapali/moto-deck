// Draws the Moto Deck app icon (version "D2": speedometer ring, mountain,
// road, map pin on the summit). Run on a Mac:
//   swiftc -O Design/make-app-icon.swift -o /tmp/icon && (cd /tmp && ./icon)
// then copy /tmp/D2-summit-pin.png to RideDeck/Assets.xcassets/AppIcon.appiconset/AppIcon.png.
// Not part of the app build.

import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let S: CGFloat = 1024
let C = CGPoint(x: 512, y: 512)

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
let orange = rgb(0xFF8C1A)
let orangeDeep = rgb(0xE0640A)
let navy = rgb(0x0E1626)
let navy2 = rgb(0x1E2D4A)
let snow = rgb(0xF4F6FA)
let red = rgb(0xE5483B)

func makeContext() -> CGContext {
    let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.translateBy(x: 0, y: S)
    ctx.scaleBy(x: 1, y: -1)        // top-left origin, y down
    return ctx
}

func save(_ ctx: CGContext, _ name: String) {
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: name) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
}

func background(_ ctx: CGContext) {
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [navy2, navy] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(g, startCenter: CGPoint(x: 512, y: 420), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 512), endRadius: 760, options: [.drawsAfterEndLocation])
}

/// Angle in degrees, 0 = right, 90 = down (y-down coordinates).
func polar(_ deg: CGFloat, _ r: CGFloat) -> CGPoint {
    let a = deg * .pi / 180
    return CGPoint(x: C.x + cos(a) * r, y: C.y + sin(a) * r)
}

/// Speedometer: 270° arc open at the bottom, ticks, red zone at the top end.
func gauge(_ ctx: CGContext, redZone: Bool = true) {
    let r: CGFloat = 400
    let start: CGFloat = 135, end: CGFloat = 405
    ctx.setLineCap(.round)
    ctx.setLineWidth(30)
    ctx.setStrokeColor(orange)
    ctx.addArc(center: C, radius: r, startAngle: start * .pi / 180, endAngle: (redZone ? 365 : end) * .pi / 180, clockwise: false)
    ctx.strokePath()
    if redZone {
        ctx.setStrokeColor(red)
        ctx.addArc(center: C, radius: r, startAngle: 371 * .pi / 180, endAngle: end * .pi / 180, clockwise: false)
        ctx.strokePath()
    }
    // ticks inside the arc
    let majors = 9
    for i in 0...(majors * 2) {
        let deg = start + (end - start) * CGFloat(i) / CGFloat(majors * 2)
        let major = i % 2 == 0
        ctx.setStrokeColor(major ? snow : rgb(0xFFFFFF, 0.45))
        ctx.setLineWidth(major ? 14 : 8)
        ctx.move(to: polar(deg, r - 36))
        ctx.addLine(to: polar(deg, r - (major ? 80 : 60)))
        ctx.strokePath()
    }
}

/// Line-art mountains with a lighter fill behind, so the road sits in front.
func mountains(_ ctx: CGContext) {
    let ridge = [CGPoint(x: 230, y: 600), CGPoint(x: 360, y: 455), CGPoint(x: 425, y: 505),
                 CGPoint(x: 545, y: 330), CGPoint(x: 700, y: 520), CGPoint(x: 745, y: 480), CGPoint(x: 815, y: 600)]
    ctx.setFillColor(rgb(0x2A3B5C))
    ctx.beginPath(); ctx.addLines(between: ridge); ctx.closePath(); ctx.fillPath()
    // snow cap
    ctx.setFillColor(snow)
    ctx.beginPath()
    ctx.addLines(between: [CGPoint(x: 545, y: 330), CGPoint(x: 600, y: 410), CGPoint(x: 570, y: 395),
                           CGPoint(x: 545, y: 425), CGPoint(x: 520, y: 392), CGPoint(x: 492, y: 407)])
    ctx.closePath(); ctx.fillPath()
    // outline
    ctx.setStrokeColor(snow)
    ctx.setLineWidth(26)
    ctx.setLineJoin(.round); ctx.setLineCap(.round)
    ctx.beginPath(); ctx.addLines(between: ridge); ctx.strokePath()
}

func cubic(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, _ t: CGFloat) -> CGPoint {
    let u = 1 - t
    return CGPoint(x: u * u * u * p0.x + 3 * u * u * t * p1.x + 3 * u * t * t * p2.x + t * t * t * p3.x,
                   y: u * u * u * p0.y + 3 * u * u * t * p1.y + 3 * u * t * t * p2.y + t * t * t * p3.y)
}

/// A road in perspective: wide at the bottom (through the gauge's gap),
/// narrowing as it winds up to the mountain, with a dashed centre line.
/// Returns a point and direction on the road at fraction `markerT`.
@discardableResult
func road(_ ctx: CGContext, markerT: CGFloat = 0.3) -> (CGPoint, CGFloat) {
    let p0 = CGPoint(x: 470, y: 1060), p1 = CGPoint(x: 700, y: 820)
    let p2 = CGPoint(x: 330, y: 700), p3 = CGPoint(x: 560, y: 590)
    let n = 120
    var left: [CGPoint] = [], right: [CGPoint] = [], mid: [CGPoint] = [], widths: [CGFloat] = []
    for i in 0...n {
        let t = CGFloat(i) / CGFloat(n)
        let p = cubic(p0, p1, p2, p3, t)
        let q = cubic(p0, p1, p2, p3, min(1, t + 0.01))
        let o = cubic(p0, p1, p2, p3, max(0, t - 0.01))
        let dx = q.x - o.x, dy = q.y - o.y
        let len = max(0.001, hypot(dx, dy))
        let nx = -dy / len, ny = dx / len
        let w = 190 * pow(1 - t, 1.35) + 14
        left.append(CGPoint(x: p.x + nx * w / 2, y: p.y + ny * w / 2))
        right.append(CGPoint(x: p.x - nx * w / 2, y: p.y - ny * w / 2))
        mid.append(p); widths.append(w)
    }
    // road edge (darker) then surface
    ctx.setFillColor(orangeDeep)
    ctx.beginPath(); ctx.addLines(between: left + right.reversed()); ctx.closePath(); ctx.fillPath()
    let inner = zip(zip(left, right), mid).map { pair, m -> (CGPoint, CGPoint) in
        let (l, r) = pair
        return (CGPoint(x: m.x + (l.x - m.x) * 0.84, y: m.y + (l.y - m.y) * 0.84),
                CGPoint(x: m.x + (r.x - m.x) * 0.84, y: m.y + (r.y - m.y) * 0.84))
    }
    ctx.setFillColor(orange)
    ctx.beginPath(); ctx.addLines(between: inner.map(\.0) + inner.map(\.1).reversed()); ctx.closePath(); ctx.fillPath()
    // dashed centre line, dashes shrink with distance
    ctx.setStrokeColor(snow)
    ctx.setLineCap(.butt)
    var i = 4
    while i < n - 8 {
        let w = widths[i]
        let dashLen = max(2, Int(w / 22))
        ctx.setLineWidth(max(3, w * 0.07))
        ctx.beginPath()
        ctx.addLines(between: Array(mid[i...min(n, i + dashLen)]))
        ctx.strokePath()
        i += dashLen * 2
    }
    let k = Int(markerT * CGFloat(n))
    let a = mid[max(0, k - 1)], b = mid[min(n, k + 1)]
    return (mid[k], atan2(b.y - a.y, b.x - a.x))
}

/// Navigation chevron (like the dash's rider marker), pointing along `angle`.
func chevron(_ ctx: CGContext, at c: CGPoint, angle: CGFloat, size s: CGFloat) {
    ctx.saveGState()
    ctx.translateBy(x: c.x, y: c.y)
    ctx.rotate(by: angle + .pi / 2)       // shape points "up" (−y)
    let pts = [CGPoint(x: 0, y: -s), CGPoint(x: s * 0.85, y: s * 0.7),
               CGPoint(x: 0, y: s * 0.22), CGPoint(x: -s * 0.85, y: s * 0.7)]
    ctx.setShadow(offset: CGSize(width: 0, height: 8), blur: 18, color: rgb(0x000000, 0.45))
    ctx.setFillColor(snow)
    ctx.beginPath(); ctx.addLines(between: pts); ctx.closePath(); ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.setStrokeColor(navy); ctx.setLineWidth(s * 0.1); ctx.setLineJoin(.round)
    ctx.beginPath(); ctx.addLines(between: pts); ctx.closePath(); ctx.strokePath()
    ctx.restoreGState()
}

/// Map pin (teardrop with a hole), tip at `tip`.
func pin(_ ctx: CGContext, tip: CGPoint, size s: CGFloat, color: CGColor) {
    let headC = CGPoint(x: tip.x, y: tip.y - s * 1.35)
    let r = s * 0.62
    let path = CGMutablePath()
    path.move(to: tip)
    path.addArc(center: headC, radius: r, startAngle: .pi * 0.25 + .pi / 2 * 0, endAngle: .pi * 0.75, clockwise: true)
    path.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 8), blur: 18, color: rgb(0x000000, 0.45))
    ctx.setFillColor(color)
    ctx.addPath(path); ctx.fillPath()
    ctx.restoreGState()
    ctx.setFillColor(navy)
    ctx.fillEllipse(in: CGRect(x: headC.x - r * 0.42, y: headC.y - r * 0.42, width: r * 0.84, height: r * 0.84))
}

// D1 – gauge + road + chevron on the road
do {
    let ctx = makeContext(); background(ctx)
    gauge(ctx); mountains(ctx)
    let (p, _) = road(ctx, markerT: 0.22)
    chevron(ctx, at: p, angle: -.pi / 2, size: 66)
    save(ctx, "D1-chevron.png")
}
// D2 – gauge + road + map pin on the summit
do {
    let ctx = makeContext(); background(ctx)
    gauge(ctx); mountains(ctx)
    road(ctx)
    pin(ctx, tip: CGPoint(x: 545, y: 318), size: 80, color: orange)
    save(ctx, "D2-summit-pin.png")
}
// D3 – gauge (no red zone) + road + chevron + small pin on the summit
do {
    let ctx = makeContext(); background(ctx)
    gauge(ctx, redZone: false); mountains(ctx)
    let (p, _) = road(ctx, markerT: 0.22)
    chevron(ctx, at: p, angle: -.pi / 2, size: 62)
    pin(ctx, tip: CGPoint(x: 545, y: 322), size: 58, color: snow)
    save(ctx, "D3-chevron-and-pin.png")
}
print("done")
