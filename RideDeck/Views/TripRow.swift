import SwiftUI

/// One trip in the Trips list: a drawing of the route on the left (from the
/// saved route, no Google request), then name, date, distance and destination.
struct TripRow: View {
    let trip: Trip
    @State private var shape: TripShape?

    var body: some View {
        TripRowContent(trip: trip, shape: shape)
            .task(id: shapeID) {
                let data = trip.offlineRoute
                shape = await Task.detached(priority: .utility) { TripShape.make(data) }.value
            }
    }

    /// Changes when the saved route changes.
    private var shapeID: String {
        "\(trip.offlineSavedAt?.timeIntervalSince1970 ?? 0)-\(trip.offlineRoute?.count ?? 0)"
    }
}

/// The row's layout (separate so a preview can draw it without `.task`).
struct TripRowContent: View {
    let trip: Trip
    let shape: TripShape?

    var body: some View {
        HStack(spacing: 14) {
            TripThumbnail(shape: shape)
                .frame(width: 68, height: 68)
            VStack(alignment: .leading, spacing: 3) {
                Text(trip.name)
                    .font(.headline)
                    .lineLimit(1)
                Text(dateText)
                    .font(.subheadline)
                    .foregroundStyle(isSoon ? Color.orange : Color.secondary)
                Text(statsText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let last = trip.stopNameList.last, !last.isEmpty {
                    Label(last, systemImage: "mappin.and.ellipse")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var dayOffset: Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: Date()),
                                  to: cal.startOfDay(for: trip.plannedDate)).day ?? 0
    }

    private var isSoon: Bool { (0...7).contains(dayOffset) }

    private var dateText: String {
        let date = trip.plannedDate.formatted(.dateTime.day().month(.abbreviated).year())
        let n = dayOffset
        let relative: String
        switch n {
        case 0: relative = "today"
        case 1: relative = "tomorrow"
        case -1: relative = "yesterday"
        case 2...: relative = "in \(n) days"
        default: relative = "\(-n) days ago"
        }
        return "\(date) · \(relative)"
    }

    private var statsText: String {
        var parts: [String] = []
        if let shape {
            parts.append(Fmt.km(shape.meters / 1000, digits: 0))
            if shape.seconds > 0 { parts.append(Self.hours(shape.seconds)) }
        }
        let count = trip.stops.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        parts.append(count == 1 ? "1 stop" : "\(count) stops")
        return parts.joined(separator: " · ")
    }

    /// "6 h 10 min", "45 min".
    private static func hours(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }
}

/// The route squeezed into a unit square (y down), plus the stops on it.
struct TripShape: Sendable {
    var points: [CGPoint]
    var stops: [CGPoint]
    var meters: Double
    var seconds: Double

    static func make(_ data: Data?) -> TripShape? {
        guard let route = SavedRoute.from(data), route.lats.count >= 2,
              route.lats.count == route.lngs.count else { return nil }
        let raw = project(lats: route.lats, lngs: route.lngs)
        let fitted = fit(raw)
        // At most ~240 points: plenty for a 68-pt picture.
        let stride = max(1, fitted.count / 240)
        var points: [CGPoint] = []
        var i = 0
        while i < fitted.count {
            points.append(fitted[i])
            i += stride
        }
        if let last = fitted.last, points.last != last { points.append(last) }
        // Stops along the way (each leg's end except the destination).
        var stops: [CGPoint] = []
        for d in route.legEndDistances.dropLast() {
            if let idx = route.cumulative.firstIndex(where: { $0 >= d }), idx < fitted.count {
                stops.append(fitted[idx])
            }
        }
        return TripShape(points: points, stops: stops, meters: route.distanceMeters, seconds: route.durationSeconds)
    }

    /// Flat projection, fine for a thumbnail: x = lng·cos(lat), y = −lat.
    private static func project(lats: [Double], lngs: [Double]) -> [CGPoint] {
        let meanLat: Double = lats.reduce(0, +) / Double(lats.count)
        let k: Double = cos(meanLat * .pi / 180)
        var out: [CGPoint] = []
        out.reserveCapacity(lats.count)
        for i in lats.indices {
            out.append(CGPoint(x: lngs[i] * k, y: -lats[i]))
        }
        return out
    }

    /// Scales into 0…1 keeping the shape, centred.
    private static func fit(_ pts: [CGPoint]) -> [CGPoint] {
        var minX = Double.greatestFiniteMagnitude, minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
        for p in pts {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        let w: Double = maxX - minX, h: Double = maxY - minY
        let size: Double = max(w, h, 1e-9)
        let offX: Double = (size - w) / 2, offY: Double = (size - h) / 2
        return pts.map { p in
            CGPoint(x: (p.x - minX + offX) / size, y: (p.y - minY + offY) / size)
        }
    }
}

/// Dark rounded tile with the route in orange, a green start dot and an
/// orange finish dot. Without a saved route: a map symbol.
struct TripThumbnail: View {
    let shape: TripShape?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.20), Color(white: 0.11)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            GridLines()
                .stroke(Color.white.opacity(0.05), lineWidth: 0.5)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            if let shape {
                Canvas { ctx, size in draw(shape, in: &ctx, size: size) }
                    .padding(10)
            } else {
                Image(systemName: "map")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.35))
            }
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        }
    }

    private func draw(_ shape: TripShape, in ctx: inout GraphicsContext, size: CGSize) {
        func at(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * size.width, y: p.y * size.height) }
        var path = Path()
        if let first = shape.points.first { path.move(to: at(first)) }
        for p in shape.points.dropFirst() { path.addLine(to: at(p)) }
        let round = StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round)
        ctx.stroke(path, with: .color(Color.orange.opacity(0.25)), style: round)
        ctx.stroke(path, with: .color(.orange), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
        for s in shape.stops { dot(&ctx, at(s), fill: .white, radius: 2.6) }
        if let first = shape.points.first { dot(&ctx, at(first), fill: .green, radius: 3.6) }
        if let last = shape.points.last { dot(&ctx, at(last), fill: .orange, radius: 4.2) }
    }

    private func dot(_ ctx: inout GraphicsContext, _ c: CGPoint, fill: Color, radius r: CGFloat) {
        let outer = CGRect(x: c.x - r - 1.5, y: c.y - r - 1.5, width: (r + 1.5) * 2, height: (r + 1.5) * 2)
        ctx.fill(Path(ellipseIn: outer), with: .color(Color(white: 0.1)))
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(fill))
    }
}

/// A faint map-like grid behind the route.
private struct GridLines: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let step: CGFloat = rect.width / 4
        var x: CGFloat = step
        while x < rect.width {
            p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: rect.height))
            x += step
        }
        var y: CGFloat = step
        while y < rect.height {
            p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: rect.width, y: y))
            y += step
        }
        return p
    }
}
