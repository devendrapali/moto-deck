import SwiftUI
import Charts
import CoreLocation
import UIKit

// MARK: - Elevation

/// Height along a ride, worked out from the recorded GPS track.
struct ElevationProfile {
    struct Sample: Identifiable {
        var km: Double
        var meters: Double
        var id: Double { km }
    }

    var samples: [Sample]
    var highest: Double
    var lowest: Double
    var climb: Double
    var descent: Double

    /// nil when the track has no usable heights (too short or all zero).
    static func make(_ track: [TrackPoint]) -> ElevationProfile? {
        let points: [TrackPoint] = track.filter { $0.alt != 0 }
        guard points.count >= 5 else { return nil }
        let smoothed: [Double] = smooth(points.map(\.alt), window: 7)
        var distances: [Double] = [0]
        distances.reserveCapacity(points.count)
        for i in 1..<points.count {
            distances.append(distances[i - 1] + step(points[i - 1], points[i]))
        }
        guard let high = smoothed.max(), let low = smoothed.min(), high - low >= 1 else { return nil }

        // Climb and descent, ignoring wobbles under 3 m (GPS noise).
        var climb: Double = 0
        var descent: Double = 0
        var anchor: Double = smoothed[0]
        for h in smoothed.dropFirst() {
            let dz: Double = h - anchor
            if abs(dz) >= 3 {
                if dz > 0 { climb += dz } else { descent -= dz }
                anchor = h
            }
        }

        // At most ~300 samples for the chart.
        let stride: Int = max(1, points.count / 300)
        var samples: [Sample] = []
        var i = 0
        while i < points.count {
            samples.append(Sample(km: distances[i] / 1000, meters: smoothed[i]))
            i += stride
        }
        if let lastKm = distances.last, samples.last?.km != lastKm / 1000, let lastH = smoothed.last {
            samples.append(Sample(km: lastKm / 1000, meters: lastH))
        }
        return ElevationProfile(samples: samples, highest: high, lowest: low, climb: climb, descent: descent)
    }

    private static func step(_ a: TrackPoint, _ b: TrackPoint) -> Double {
        let ca = CLLocationCoordinate2D(latitude: a.lat, longitude: a.lon)
        let cb = CLLocationCoordinate2D(latitude: b.lat, longitude: b.lon)
        return Geo.distance(ca, cb)
    }

    private static func smooth(_ values: [Double], window: Int) -> [Double] {
        let half: Int = window / 2
        var out: [Double] = []
        out.reserveCapacity(values.count)
        for i in values.indices {
            let lo: Int = max(0, i - half)
            let hi: Int = min(values.count - 1, i + half)
            var sum: Double = 0
            for j in lo...hi { sum += values[j] }
            out.append(sum / Double(hi - lo + 1))
        }
        return out
    }
}

struct ElevationChart: View {
    var profile: ElevationProfile

    var body: some View {
        let low: Double = profile.lowest
        let high: Double = profile.highest
        let pad: Double = max(10, (high - low) * 0.1)
        Chart(profile.samples) { (s: ElevationProfile.Sample) in
            AreaMark(x: .value("km", s.km), yStart: .value("Base", low - pad), yEnd: .value("Height", s.meters))
                .foregroundStyle(LinearGradient(colors: [.orange.opacity(0.45), .orange.opacity(0.05)],
                                                startPoint: .top, endPoint: .bottom))
            LineMark(x: .value("km", s.km), y: .value("Height", s.meters))
                .foregroundStyle(.orange)
                .lineStyle(StrokeStyle(lineWidth: 2))
        }
        .chartYScale(domain: (low - pad)...(high + pad))
        .chartXScale(domain: 0...max(profile.samples.last?.km ?? 1, 0.1))
        .chartXAxisLabel("km")
        .chartYAxisLabel("m")
    }
}

// MARK: - Ride summary card

/// A picture of a ride to share (Instagram, WhatsApp…): route line, the
/// main numbers and the height profile over the rider's header photo.
struct RideCardView: View {
    var ride: Ride
    var track: [TrackPoint]
    var profile: ElevationProfile?
    var header: UIImage?
    var riderName: String
    var bikeName: String

    static let size = CGSize(width: 360, height: 450)

    var body: some View {
        ZStack {
            background
            VStack(alignment: .leading, spacing: 10) {
                titleBlock
                RouteLine(points: Self.thinned(track))
                    .stroke(Color.orange, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    .shadow(color: .orange.opacity(0.8), radius: 6)
                    .overlay { RouteEnds(points: Self.thinned(track)) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 12)
                statsGrid
                if let profile {
                    ProfileShape(profile: profile)
                        .fill(LinearGradient(colors: [.orange.opacity(0.7), .orange.opacity(0.1)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(height: 34)
                }
                footer
            }
            .padding(18)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private var background: some View {
        ZStack {
            if let header {
                Image(uiImage: header).resizable().scaledToFill()
                    .frame(width: Self.size.width, height: Self.size.height)
                    .clipped()
                    .blur(radius: 2)
            } else {
                LinearGradient(colors: [Color(red: 0.35, green: 0.16, blue: 0.02), .black],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            LinearGradient(colors: [.black.opacity(0.55), .black.opacity(0.35), .black.opacity(0.85)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(ride.title).font(.system(size: 24, weight: .heavy)).lineLimit(2)
            Text(ride.startDate.formatted(date: .long, time: .shortened))
                .font(.system(size: 12, weight: .medium)).opacity(0.8)
            let who: String = [riderName, bikeName].filter { !$0.isEmpty }.joined(separator: " · ")
            if !who.isEmpty {
                Text(who).font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
            }
        }
    }

    private var statsGrid: some View {
        let columns: [GridItem] = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
            stat(Fmt.km(ride.distanceKm, digits: 1), "Distance")
            stat(Fmt.duration(ride.movingSeconds), "Moving time")
            stat(String(format: "%.0f km/h", ride.averageSpeedKmh), "Average")
            stat(String(format: "%.0f km/h", ride.maxSpeedKmh), "Top speed")
            if let profile {
                stat("\(Int(profile.highest.rounded()).formatted()) m", "Highest")
                stat("\(Int(profile.climb.rounded()).formatted()) m", "Climb")
            } else {
                stat("\(Int(ride.elevationGainMeters).formatted()) m", "Climb")
            }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 17, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(label.uppercased()).font(.system(size: 9, weight: .semibold)).opacity(0.7)
        }
    }

    private var footer: some View {
        HStack(spacing: 5) {
            Image(systemName: "gauge.with.dots.needle.67percent")
            Text("Recorded with Moto Deck")
            Spacer()
        }
        .font(.system(size: 10, weight: .semibold))
        .opacity(0.75)
    }

    /// At most ~500 points: plenty for a picture, quick to draw.
    static func thinned(_ track: [TrackPoint]) -> [TrackPoint] {
        guard track.count > 500 else { return track }
        let step: Int = track.count / 500 + 1
        var out: [TrackPoint] = Swift.stride(from: 0, to: track.count, by: step).map { track[$0] }
        if let last = track.last { out.append(last) }
        return out
    }

    /// Renders the card as a 1080 × 1350 picture.
    @MainActor
    static func image(ride: Ride, track: [TrackPoint], profile: ElevationProfile?, header: UIImage?,
                      riderName: String, bikeName: String) -> UIImage? {
        let card = RideCardView(ride: ride, track: track, profile: profile, header: header,
                                riderName: riderName, bikeName: bikeName)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        return renderer.uiImage
    }
}

/// The ride's track fitted into the frame (north up).
struct RouteLine: Shape {
    var points: [TrackPoint]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let mapped: [CGPoint] = RouteLine.fit(points, in: rect)
        guard let first = mapped.first else { return path }
        path.move(to: first)
        for p in mapped.dropFirst() { path.addLine(to: p) }
        return path
    }

    static func fit(_ points: [TrackPoint], in rect: CGRect) -> [CGPoint] {
        guard points.count > 1 else { return [] }
        let lats: [Double] = points.map(\.lat)
        let lons: [Double] = points.map(\.lon)
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLon = lons.min(), let maxLon = lons.max() else { return [] }
        let midLat: Double = (minLat + maxLat) / 2
        let midLon: Double = (minLon + maxLon) / 2
        let lonScale: Double = cos(midLat * .pi / 180)
        let w: Double = max((maxLon - minLon) * lonScale, 1e-6)
        let h: Double = max(maxLat - minLat, 1e-6)
        let scale: Double = min(Double(rect.width) / w, Double(rect.height) / h)
        let cx: Double = Double(rect.midX)
        let cy: Double = Double(rect.midY)
        return points.map { (p: TrackPoint) -> CGPoint in
            let x: Double = cx + (p.lon - midLon) * lonScale * scale
            let y: Double = cy - (p.lat - midLat) * scale
            return CGPoint(x: x, y: y)
        }
    }
}

/// Green start and red finish dots on the route line.
struct RouteEnds: View {
    var points: [TrackPoint]

    var body: some View {
        GeometryReader { geo in
            let mapped: [CGPoint] = RouteLine.fit(points, in: CGRect(origin: .zero, size: geo.size))
            if let start = mapped.first, let end = mapped.last {
                dot(.green).position(start)
                dot(.red).position(end)
            }
        }
    }

    private func dot(_ color: Color) -> some View {
        Circle().fill(color).frame(width: 12, height: 12).overlay(Circle().stroke(.white, lineWidth: 2))
    }
}

/// Filled height profile for the card.
struct ProfileShape: Shape {
    var profile: ElevationProfile

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let lastKm = profile.samples.last?.km, lastKm > 0 else { return path }
        let range: Double = max(profile.highest - profile.lowest, 1)
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        for s in profile.samples {
            let x: Double = Double(rect.minX) + s.km / lastKm * Double(rect.width)
            let y: Double = Double(rect.maxY) - (s.meters - profile.lowest) / range * Double(rect.height)
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Preview of the card with a Share button.
struct RideCardSheet: View {
    var image: UIImage
    var title: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .shadow(radius: 10)
                    .padding(.horizontal)
                ShareLink(item: Image(uiImage: image), preview: SharePreview(title, image: Image(uiImage: image))) {
                    Label("Share or save picture", systemImage: "square.and.arrow.up")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.horizontal)
                Text("Uses your Home header photo as the background. Change it in Home → Customize.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            .padding(.vertical)
            .navigationTitle("Ride card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
