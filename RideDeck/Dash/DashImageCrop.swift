import UIKit

/// Which part of a "My images" picture the dash shows: zoom (1 = fills the
/// 526×300 frame, below 1 down to "whole picture fits" with black edges, up
/// to 4) and the point of the picture at the frame's centre (0…1 of its
/// width/height). Saved per picture (`DashImage.cropZoom/cropX/cropY`).
struct DashImageCrop: Equatable {
    var zoom: Double = 1
    var centerX: Double = 0.5
    var centerY: Double = 0.5

    static let standard = DashImageCrop()
    static let maxZoom: Double = 4

    /// Smallest zoom for this picture: the whole picture fits the frame.
    static func minZoom(for size: CGSize) -> Double {
        let t = DashRenderer.size
        guard size.width > 0, size.height > 0 else { return 1 }
        let fill: Double = max(t.width / size.width, t.height / size.height)
        let fit: Double = min(t.width / size.width, t.height / size.height)
        return fit / fill
    }

    /// Where the picture is drawn in the 526×300 frame.
    func drawRect(for size: CGSize) -> CGRect {
        let t = DashRenderer.size
        guard size.width > 0, size.height > 0 else { return CGRect(origin: .zero, size: t) }
        let fill: Double = max(t.width / size.width, t.height / size.height)
        let z: Double = min(Self.maxZoom, max(Self.minZoom(for: size), zoom))
        let w: Double = size.width * fill * z
        let h: Double = size.height * fill * z
        let x: Double = Self.place(frame: t.width, drawn: w, center: centerX)
        let y: Double = Self.place(frame: t.height, drawn: h, center: centerY)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Left (or top) edge: keeps the chosen point centred, but never leaves
    /// a gap when the picture is bigger than the frame; centred when smaller.
    private static func place(frame: Double, drawn: Double, center: Double) -> Double {
        if drawn <= frame { return (frame - drawn) / 2 }
        let wanted: Double = frame / 2 - center * drawn
        return min(0, max(frame - drawn, wanted))
    }

    /// The same crop with zoom and centre pulled back into the allowed range
    /// (so a drag past the edge doesn't keep counting).
    func clamped(for size: CGSize) -> DashImageCrop {
        let t = DashRenderer.size
        let rect = drawRect(for: size)
        var c = self
        c.zoom = min(Self.maxZoom, max(Self.minZoom(for: size), zoom))
        c.centerX = rect.width > 0 ? Double((t.width / 2 - rect.minX) / rect.width) : 0.5
        c.centerY = rect.height > 0 ? Double((t.height / 2 - rect.minY) / rect.height) : 0.5
        return c
    }

    /// The 526×300 picture the dash gets.
    func render(_ image: UIImage) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rect = drawRect(for: image.size)
        return UIGraphicsImageRenderer(size: DashRenderer.size, format: format).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: DashRenderer.size))
            image.draw(in: rect)
        }
    }
}
