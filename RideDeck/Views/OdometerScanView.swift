import SwiftUI
import PhotosUI
import UIKit

/// "Scan odometer from the dash": take or choose a photo of the dash, read
/// the number after "ODO" on the phone (Apple Vision, offline, free), let
/// the rider check it, then save it as the bike's odometer.
struct OdometerScanView: View {
    @Bindable var bike: Bike
    @Environment(\.dismiss) private var dismiss

    @State private var showCamera = false
    @State private var libraryItem: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var reading = false
    @State private var candidates: [OdometerReader.Candidate] = []
    @State private var valueText = ""
    @State private var message: String?

    private var value: Int? { Int(valueText.filter { $0.isNumber }) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { showCamera = true } label: {
                            Label("Take a photo of the dash", systemImage: "camera")
                        }
                    }
                    PhotosPicker(selection: $libraryItem, matching: .images) {
                        Label("Choose a photo", systemImage: "photo")
                    }
                } footer: {
                    Text("Bike on, dash showing \"ODO … km\". Hold the phone straight, fill the frame with the dash and avoid glare. The photo is read on the phone and is not saved.")
                }

                if let photo {
                    Section {
                        Image(uiImage: photo)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 220)
                            .frame(maxWidth: .infinity)
                    }
                }

                if reading {
                    Section { ProgressView("Reading the photo…") }
                } else if photo != nil {
                    resultSection
                }
            }
            .navigationTitle("Scan odometer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(value == nil || value == 0)
                }
            }
            .sheet(isPresented: $showCamera) {
                CameraPicker { image in
                    showCamera = false
                    if let image { use(image) }
                }
                .ignoresSafeArea()
            }
            .onChange(of: libraryItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        use(image)
                    }
                    libraryItem = nil
                }
            }
        }
    }

    @ViewBuilder
    private var resultSection: some View {
        Section {
            HStack {
                Text("Odometer")
                Spacer()
                TextField("km", text: $valueText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .font(.title3.monospacedDigit().weight(.semibold))
                Text("km").foregroundStyle(.secondary)
            }
            if candidates.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(candidates.prefix(6), id: \.km) { c in
                            Button("\(c.km)") { valueText = String(c.km) }
                                .buttonStyle(.bordered)
                                .tint(String(c.km) == valueText ? .orange : .gray)
                        }
                    }
                }
            }
            Text("In the app now: \(Int(bike.odometerKm.rounded())) km")
                .foregroundStyle(.secondary)
            if let value, Double(value) < bike.odometerKm - 1 {
                Label("This is lower than the app's odometer. Check the number before saving.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Reading")
        } footer: {
            Text(message ?? "Check the number against the dash. Tap another number if the wrong one was picked, or type it.")
        }
    }

    private func use(_ image: UIImage) {
        photo = image
        reading = true
        candidates = []
        message = nil
        let current = bike.odometerKm
        Task {
            var found: [OdometerReader.Candidate] = []
            if let cg = image.normalizedCGImage() {
                found = await OdometerReader.read(cg, current: current)
            }
            candidates = found
            reading = false
            if let best = found.first, best.km >= 10 {
                valueText = String(best.km)
            } else {
                valueText = ""
                message = "No odometer number found. Try again closer and without glare, or type the number."
            }
        }
    }

    private func save() {
        guard let value, value > 0 else { return }
        bike.odometerKm = Double(value)
        dismiss()
    }
}

private extension UIImage {
    /// The picture upright (camera photos carry an orientation flag Vision
    /// would otherwise ignore), scaled to at most 2000 px.
    func normalizedCGImage() -> CGImage? {
        let longest = max(size.width, size.height)
        let scaleDown: CGFloat = longest > 2000 ? 2000 / longest : 1
        let target = CGSize(width: size.width * scaleDown, height: size.height * scaleDown)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
        return image.cgImage
    }
}

/// The system camera, returning one photo (nil when cancelled).
struct CameraPicker: UIViewControllerRepresentable {
    var onDone: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onDone: (UIImage?) -> Void
        init(onDone: @escaping (UIImage?) -> Void) { self.onDone = onDone }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onDone(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onDone(nil)
        }
    }
}
