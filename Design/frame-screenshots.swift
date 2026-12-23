// Puts each app screenshot in a simple phone frame with a caption above it
// (App Store style, 1320 × 2868). Run on a Mac:
//   swift Design/frame-screenshots.swift <screenshots folder> <output folder>
// Screenshots are named like "03-navigation.png"; the part after the number
// picks the caption below. Screens without a caption are skipped.
import AppKit
import CoreGraphics

let captions: [String: (String, String)] = [
    "home": ("Your bike at a glance", "Rides, service due, fuel and documents\non one screen"),
    "planner": ("Plan with Google Maps", "Stops, saved places and links\nshared from Google Maps"),
    "navigation": ("Turn-by-turn on your dash", "Keeps working with the phone\nlocked in your pocket"),
    "dash": ("Your Tripper dash, your way", "Map, turn arrow, ride stats\nor your own photos"),
    "garage": ("Service reminders that matter", "Maintenance by kilometres and months,\nwith your service history"),
    "spending": ("Know what your bike costs", "Fuel economy and every rupee spent"),
    "rideDetail": ("Every ride, remembered", "Track, elevation and stats –\nexport to GPX"),
    "rideCard": ("Share your ride", "A ride card for your feed in one tap"),
    "tripDetail": ("Trips you can ride offline", "Save the route and map\nfor roads without signal"),
    "wallet": ("Documents always with you", "Licence, bluebook and insurance\nwith expiry reminders"),
    "sos": ("Help when you need it", "One tap to call or share\nyour location"),
]

let canvas = CGSize(width: 1320, height: 2868)
let orange = NSColor(srgbRed: 1.0, green: 0.584, blue: 0.0, alpha: 1)

func frame(_ shot: CGImage, title: String, subtitle: String) -> CGImage? {
    let w = Int(canvas.width), h = Int(canvas.height)
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    // Background: near-black gradient with a soft orange glow at the top.
    let bg = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                        colors: [NSColor(srgbRed: 0.10, green: 0.10, blue: 0.11, alpha: 1).cgColor,
                                 NSColor(srgbRed: 0.03, green: 0.03, blue: 0.035, alpha: 1).cgColor] as CFArray,
                        locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: canvas.height), end: .zero, options: [])
    let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                          colors: [orange.withAlphaComponent(0.28).cgColor, orange.withAlphaComponent(0).cgColor] as CFArray,
                          locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: canvas.width / 2, y: canvas.height - 260), startRadius: 0,
                           endCenter: CGPoint(x: canvas.width / 2, y: canvas.height - 260), endRadius: 900, options: [])

    // Caption.
    let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ns
    let center = NSMutableParagraphStyle()
    center.alignment = .center
    let titleAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 86, weight: .bold), .foregroundColor: NSColor.white, .paragraphStyle: center]
    let subAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 46, weight: .regular),
        .foregroundColor: NSColor(srgbRed: 0.68, green: 0.68, blue: 0.71, alpha: 1), .paragraphStyle: center]
    let textWidth = canvas.width - 140
    let titleText = NSAttributedString(string: title, attributes: titleAttrs)
    let titleHeight = titleText.boundingRect(with: CGSize(width: textWidth, height: 400),
                                             options: [.usesLineFragmentOrigin]).height
    let titleTop = canvas.height - 150
    titleText.draw(with: CGRect(x: 70, y: titleTop - titleHeight, width: textWidth, height: titleHeight),
                   options: [.usesLineFragmentOrigin])
    let subText = NSAttributedString(string: subtitle, attributes: subAttrs)
    let subHeight = subText.boundingRect(with: CGSize(width: textWidth, height: 400),
                                         options: [.usesLineFragmentOrigin]).height
    subText.draw(with: CGRect(x: 70, y: titleTop - titleHeight - 28 - subHeight, width: textWidth, height: subHeight),
                 options: [.usesLineFragmentOrigin])
    NSGraphicsContext.restoreGraphicsState()

    // Phone: the screenshot with rounded corners in a black bezel with a thin edge.
    let screenHeight: CGFloat = 2200
    let screenWidth = screenHeight * CGFloat(shot.width) / CGFloat(shot.height)
    let screen = CGRect(x: (canvas.width - screenWidth) / 2, y: 130, width: screenWidth, height: screenHeight)
    let radius: CGFloat = screenWidth * 0.125
    let bezel = screen.insetBy(dx: -24, dy: -24)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -20), blur: 70, color: NSColor.black.withAlphaComponent(0.7).cgColor)
    ctx.addPath(CGPath(roundedRect: bezel, cornerWidth: radius + 24, cornerHeight: radius + 24, transform: nil))
    ctx.setFillColor(NSColor.black.cgColor)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(CGPath(roundedRect: bezel.insetBy(dx: 2, dy: 2), cornerWidth: radius + 22, cornerHeight: radius + 22, transform: nil))
    ctx.setStrokeColor(NSColor(srgbRed: 0.30, green: 0.30, blue: 0.32, alpha: 1).cgColor)
    ctx.setLineWidth(4)
    ctx.strokePath()
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: screen, cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.clip()
    ctx.interpolationQuality = .high
    ctx.draw(shot, in: screen)
    ctx.restoreGState()
    return ctx.makeImage()
}

let args = CommandLine.arguments
guard args.count == 3 else {
    print("usage: swift frame-screenshots.swift <screenshots folder> <output folder>")
    exit(1)
}
let input = URL(fileURLWithPath: args[1]), output = URL(fileURLWithPath: args[2])
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let files = (try? FileManager.default.contentsOfDirectory(at: input, includingPropertiesForKeys: nil)) ?? []
var made = 0
for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where file.pathExtension == "png" {
    let stem = file.deletingPathExtension().lastPathComponent
    let key = stem.split(separator: "-", maxSplits: 1).last.map(String.init) ?? stem
    guard let caption = captions[key],
          let source = CGImageSourceCreateWithURL(file as CFURL, nil),
          let shot = CGImageSourceCreateImageAtIndex(source, 0, nil),
          let framed = frame(shot, title: caption.0, subtitle: caption.1) else { continue }
    let rep = NSBitmapImageRep(cgImage: framed)
    try rep.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("\(stem).png"))
    made += 1
}
print("Framed \(made) screenshots into \(output.path)")
