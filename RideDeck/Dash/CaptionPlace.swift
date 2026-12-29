import CoreGraphics

/// Where the caption goes on a "My images" picture. The very corner at the
/// bottom left belongs to the dash's own turn bubble, so "left" starts
/// right next to it.
enum CaptionPlace: String, CaseIterable, Identifiable {
    case bottomRight, bottomCenter, bottomLeft, topCenter

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bottomRight: return "Bottom right"
        case .bottomCenter: return "Bottom centre"
        case .bottomLeft: return "Bottom left (next to the turn bubble)"
        case .topCenter: return "Top centre"
        }
    }

    /// Empty space between the caption box and the visible edge.
    private static let edge: CGFloat = 10

    /// The widest the box may be here.
    func maxWidth(_ vp: DashViewport, height: CGFloat) -> CGFloat {
        if self == .topCenter { return 300 }
        let span = Self.bottomSpan(vp, height: height)
        return span.right - span.left
    }

    /// The box for a caption `width` × `height` (padding included).
    func box(width: CGFloat, height: CGFloat, _ vp: DashViewport) -> CGRect {
        let span = Self.bottomSpan(vp, height: height)
        let middle: CGFloat = DashViewport.center.x - width / 2
        let x: CGFloat
        switch self {
        case .topCenter:
            return CGRect(x: middle, y: vp.topY(forWidth: width) + Self.edge, width: width, height: height)
        case .bottomRight: x = span.right - width
        case .bottomLeft: x = span.left
        // The middle of the dash; a long text moves right, clear of the bubble.
        case .bottomCenter: x = min(max(middle, span.left), span.right - width)
        }
        return CGRect(x: x, y: span.bottom - height, width: width, height: height)
    }

    /// Free space between the turn bubble and the round edge.
    private static func bottomSpan(_ vp: DashViewport, height: CGFloat) -> (left: CGFloat, right: CGFloat, bottom: CGFloat) {
        let bottom: CGFloat = DashRenderer.size.height - edge
        return (DashViewport.bubble.maxX + 6, vp.maxX(from: bottom - height, to: bottom) - edge, bottom)
    }
}
