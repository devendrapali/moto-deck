import UIKit

/// The Greeting screen: "Good morning" (by the clock) or the rider's own
/// words, a name below it, over one picture of its own.
struct DashGreeting {
    var image: UIImage?             // already cut to 526×300
    var line = ""
    var name = ""
    var overlay = UIColor.black
    var overlayOpacity: Double = DashGreeting.defaultOpacity
    var outline = true

    static let imageFile = "dash-greeting.jpg"
    static let defaultOpacity: Double = 0.3
    static let maxOpacity: Double = 0.9
    static let defaultColor = "#000000"
    /// How long it shows after the dash connects.
    static let connectSeconds: Double = 6

    /// Morning 5–12, afternoon 12–17, evening the rest.
    static func automatic(hour: Int) -> String {
        switch hour {
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        default: return "Good evening"
        }
    }

    /// From the settings; an empty name field means the bike's name.
    static func current(image: UIImage?, bikeName: String, now: Date = Date()) -> DashGreeting {
        let ownName = AppSettings.dashGreetingName.trimmingCharacters(in: .whitespaces)
        let custom = AppSettings.dashGreetingText.trimmingCharacters(in: .whitespaces)
        let hour = Calendar.current.component(.hour, from: now)
        return DashGreeting(image: image,
                            line: AppSettings.dashGreetingCustom ? custom : automatic(hour: hour),
                            name: ownName.isEmpty ? bikeName : ownName,
                            overlay: color(hex: AppSettings.dashGreetingColor),
                            overlayOpacity: AppSettings.dashGreetingOpacity,
                            outline: AppSettings.dashGreetingOutline)
    }

    // MARK: Colour as "#RRGGBB" (UserDefaults, backups)

    static func color(hex: String) -> UIColor {
        guard let value = UInt32(hex.replacingOccurrences(of: "#", with: ""), radix: 16), value <= 0xFFFFFF else { return .black }
        let red = CGFloat((value >> 16) & 0xFF) / 255
        let green = CGFloat((value >> 8) & 0xFF) / 255
        let blue = CGFloat(value & 0xFF) / 255
        return UIColor(red: red, green: green, blue: blue, alpha: 1)
    }

    static func hex(_ color: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return defaultColor }
        // Wide-colour picks can lie outside 0…1.
        func byte(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}

extension DashImageCrop {
    /// "zoom,x,y" for a picture whose crop is kept in the settings.
    var text: String { "\(zoom),\(centerX),\(centerY)" }

    init(text: String) {
        let parts = text.split(separator: ",").compactMap { Double($0) }.filter(\.isFinite)
        self = parts.count == 3 ? DashImageCrop(zoom: parts[0], centerX: parts[1], centerY: parts[2]) : .standard
    }
}

extension Notification.Name {
    /// A backup put dash settings (and the greeting picture) back.
    static let dashSettingsRestored = Notification.Name("dashSettingsRestored")
}
