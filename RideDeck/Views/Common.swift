import SwiftUI
import PhotosUI
import UIKit
import MessageUI
import VisionKit
import LocalAuthentication

// MARK: - Images

extension UIImage {
    /// Shrinks big photos before storing them.
    func resized(maxDimension: CGFloat) -> UIImage {
        let largest = max(size.width, size.height)
        guard largest > maxDimension else { return self }
        let scale = maxDimension / largest
        let newSize = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: newSize))
        }
    }

    func storedJPEG(maxDimension: CGFloat = 1600) -> Data? {
        resized(maxDimension: maxDimension).jpegData(compressionQuality: 0.82)
    }
}

/// Files kept outside the database (dashboard header photo).
enum FileStore {
    static func url(_ name: String) -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(name)
    }

    static func loadImage(_ name: String) -> UIImage? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return UIImage(data: data)
    }

    static func save(_ data: Data?, as name: String) {
        if let data {
            try? data.write(to: url(name), options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: url(name))
        }
    }
}

/// A PhotosPicker that hands back JPEG data.
struct PhotoPickerButton<Content: View>: View {
    var maxDimension: CGFloat = 1600
    var onPick: (Data) -> Void
    @ViewBuilder var label: () -> Content
    @State private var item: PhotosPickerItem?

    var body: some View {
        PhotosPicker(selection: $item, matching: .images) {
            label()
        }
        .onChange(of: item) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self),
                   let image = UIImage(data: data),
                   let jpeg = image.storedJPEG(maxDimension: maxDimension) {
                    await MainActor.run { onPick(jpeg) }
                }
                await MainActor.run { item = nil }
            }
        }
    }
}

// MARK: - Small building blocks

struct StatBox: View {
    var value: String
    var label: String
    var symbol: String? = nil
    var tint: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let symbol {
                Image(systemName: symbol).font(.caption).foregroundStyle(.secondary)
            }
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Number entry. A zero value shows as a grey "0" placeholder, so typing
/// replaces it; tapping a filled field selects the number so typing
/// replaces it too. Leaving the field empty stores 0.
struct DecimalField: View {
    var title: String
    @Binding var value: Double
    var suffix: String = ""

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField("0", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 140)
                .focused($focused)
                .onChange(of: text) { _, newText in
                    if focused { value = Self.parse(newText) }
                }
                .onChange(of: focused) { _, isFocused in
                    if isFocused {
                        // Select the whole number so the first key press replaces it.
                        DispatchQueue.main.async {
                            UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
                        }
                    } else {
                        text = Self.display(value)
                    }
                }
                .onChange(of: value) { _, newValue in
                    // Changed elsewhere (e.g. "Done today"): show it unless typing.
                    if !focused, Self.parse(text) != newValue { text = Self.display(newValue) }
                }
                .onAppear { text = Self.display(value) }
            if !suffix.isEmpty {
                Text(suffix).foregroundStyle(.secondary)
            }
        }
    }

    private static let formatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        f.maximumFractionDigits = 3
        return f
    }()

    /// Empty for 0, so the placeholder shows.
    static func display(_ value: Double) -> String {
        value == 0 ? "" : (formatter.string(from: NSNumber(value: value)) ?? String(value))
    }

    /// Empty or unreadable text counts as 0. Accepts "." or "," as the decimal mark.
    static func parse(_ text: String) -> Double {
        let trimmed: String = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return 0 }
        if let n = formatter.number(from: trimmed) { return n.doubleValue }
        return Double(trimmed.replacingOccurrences(of: ",", with: ".")) ?? 0
    }
}

// MARK: - Document scanner (camera)

struct DocumentScanner: UIViewControllerRepresentable {
    var onScan: ([UIImage]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: DocumentScanner
        init(_ parent: DocumentScanner) { self.parent = parent }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                          didFinishWith scan: VNDocumentCameraScan) {
            var pages: [UIImage] = []
            for i in 0..<scan.pageCount { pages.append(scan.imageOfPage(at: i)) }
            parent.onScan(pages)
            parent.dismiss()
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.dismiss()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            parent.dismiss()
        }
    }
}

// MARK: - SMS composer

struct MessageComposer: UIViewControllerRepresentable {
    var recipients: [String]
    var body: String
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let vc = MFMessageComposeViewController()
        vc.recipients = recipients
        vc.body = body
        vc.messageComposeDelegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: MFMessageComposeViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        let parent: MessageComposer
        init(_ parent: MessageComposer) { self.parent = parent }

        func messageComposeViewController(_ controller: MFMessageComposeViewController,
                                          didFinishWith result: MessageComposeResult) {
            parent.dismiss()
        }
    }
}

// MARK: - Face ID

enum BiometricLock {
    static func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return true }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

// MARK: - GPX export

enum GPXExporter {
    static func file(for ride: Ride) -> URL? {
        let iso = ISO8601DateFormatter()
        var gpx = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Moto Deck" xmlns="http://www.topografix.com/GPX/1/1">
        <trk><name>\(ride.title.replacingOccurrences(of: "&", with: "and"))</name><trkseg>

        """
        for p in ride.track {
            gpx += "<trkpt lat=\"\(p.lat)\" lon=\"\(p.lon)\"><ele>\(Int(p.alt))</ele><time>\(iso.string(from: Date(timeIntervalSince1970: p.t)))</time></trkpt>\n"
        }
        gpx += "</trkseg></trk></gpx>\n"
        let safeName = ride.startDate.formatted(.iso8601.year().month().day())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Ride-\(safeName).gpx")
        do {
            try gpx.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}

/// Draws a recorded track as a simple line (no map tiles needed).
struct TrackSketch: View {
    var points: [TrackPoint]

    var body: some View {
        Canvas { context, size in
            guard points.count > 1 else { return }
            let lats = points.map(\.lat), lons = points.map(\.lon)
            guard let minLat = lats.min(), let maxLat = lats.max(),
                  let minLon = lons.min(), let maxLon = lons.max() else { return }
            let midLat = (minLat + maxLat) / 2
            let lonScale = cos(midLat * .pi / 180)
            let w = max((maxLon - minLon) * lonScale, 1e-6)
            let h = max(maxLat - minLat, 1e-6)
            let scale = min((size.width - 24) / w, (size.height - 24) / h)
            func pt(_ p: TrackPoint) -> CGPoint {
                CGPoint(x: size.width / 2 + ((p.lon - (minLon + maxLon) / 2) * lonScale) * scale,
                        y: size.height / 2 - (p.lat - midLat) * scale)
            }
            var path = Path()
            path.move(to: pt(points[0]))
            for p in points.dropFirst() { path.addLine(to: pt(p)) }
            context.stroke(path, with: .color(.orange), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            let start = pt(points[0]), end = pt(points[points.count - 1])
            context.fill(Path(ellipseIn: CGRect(x: start.x - 6, y: start.y - 6, width: 12, height: 12)), with: .color(.green))
            context.fill(Path(ellipseIn: CGRect(x: end.x - 6, y: end.y - 6, width: 12, height: 12)), with: .color(.red))
        }
    }
}
