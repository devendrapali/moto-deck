import SwiftUI
import UIKit

/// "Adjust picture": pinch to zoom, drag to move, and see exactly what the
/// dash will show (round screen and turn bubble dimmed, caption included).
struct DashImageCropView: View {
    private let imageData: Data?
    private let startCrop: DashImageCrop
    private let frame: (UIImage) -> DashFrameData
    private let onSave: (DashImageCrop) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var source: UIImage?
    @State private var crop = DashImageCrop.standard
    @State private var gestureStart: DashImageCrop?
    @State private var preview: UIImage?
    private let renderer = DashRenderer()

    /// `frame` puts the cropped picture on the dash screen it belongs to.
    init(imageData: Data?, crop: DashImageCrop, frame: @escaping (UIImage) -> DashFrameData,
         onSave: @escaping (DashImageCrop) -> Void) {
        self.imageData = imageData
        startCrop = crop
        self.frame = frame
        self.onSave = onSave
    }

    /// A "My images" picture, shown with its caption.
    init(image: DashImage) {
        self.init(imageData: image.imageData, crop: image.crop, frame: { picture in
            var d = DashFrameData()
            d.screen = .images
            d.image = picture
            d.imageCaption = image.caption
            d.captionPlace = AppSettings.dashCaptionPlace
            return d
        }, onSave: { image.crop = $0 })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    previewArea
                        .listRowInsets(EdgeInsets())
                } footer: {
                    Text("Pinch to zoom, drag to move. The darkened parts are hidden by the dash's round screen and its turn bubble.")
                }
                if let source {
                    Section("Zoom") {
                        Slider(value: zoomBinding(source),
                               in: DashImageCrop.minZoom(for: source.size)...DashImageCrop.maxZoom) {
                            Text("Zoom")
                        } minimumValueLabel: {
                            Image(systemName: "minus.magnifyingglass")
                        } maximumValueLabel: {
                            Image(systemName: "plus.magnifyingglass")
                        }
                        Button("Fill the screen, centred") { set(.standard) }
                        Button("Show the whole picture") {
                            set(DashImageCrop(zoom: DashImageCrop.minZoom(for: source.size), centerX: 0.5, centerY: 0.5))
                        }
                    }
                }
            }
            .navigationTitle("Adjust picture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(crop)
                        dismiss()
                    }
                    .disabled(source == nil)
                }
            }
            .onAppear {
                if let data = imageData, let ui = UIImage(data: data) {
                    source = ui
                    crop = startCrop.clamped(for: ui.size)
                    redraw()
                }
            }
        }
    }

    private var previewArea: some View {
        GeometryReader { geo in
            let factor: Double = Double(DashRenderer.size.width / max(1, geo.size.width))
            ZStack {
                Color.black
                if let preview {
                    Image(uiImage: preview)
                        .resizable()
                        .interpolation(.medium)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                SimultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in drag(value.translation, factor: factor) }
                        .onEnded { _ in gestureStart = nil },
                    MagnificationGesture()
                        .onChanged { scale in pinch(Double(scale)) }
                        .onEnded { _ in gestureStart = nil }
                )
            )
        }
        .aspectRatio(DashRenderer.size.width / DashRenderer.size.height, contentMode: .fit)
    }

    private func zoomBinding(_ source: UIImage) -> Binding<Double> {
        Binding(get: { crop.zoom }, set: { z in
            var c = crop
            c.zoom = z
            set(c)
        })
    }

    /// Moving the finger right moves the picture right (shows more of its left).
    private func drag(_ t: CGSize, factor: Double) {
        guard let source else { return }
        let start = gestureStart ?? crop
        if gestureStart == nil { gestureStart = crop }
        let rect = start.drawRect(for: source.size)
        var c = crop
        c.centerX = start.centerX - Double(t.width) * factor / Double(max(1, rect.width))
        c.centerY = start.centerY - Double(t.height) * factor / Double(max(1, rect.height))
        set(c)
    }

    private func pinch(_ scale: Double) {
        let start = gestureStart ?? crop
        if gestureStart == nil { gestureStart = crop }
        var c = crop
        c.zoom = start.zoom * scale
        set(c)
    }

    private func set(_ c: DashImageCrop) {
        guard let source else { return }
        crop = c.clamped(for: source.size)
        redraw()
    }

    private func redraw() {
        guard let source else { return }
        var d = frame(crop.render(source))
        d.safeInset = AppSettings.dashSafeInset
        preview = renderer.makeImage(d)
    }
}
