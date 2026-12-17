import SwiftUI
import SwiftData
import Combine
import UIKit

struct DashView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var dash: DashController
    @Query(sort: \DashImage.createdAt) private var images: [DashImage]

    @AppStorage(SettingsKey.dashSSID) private var ssid = ""
    @AppStorage(SettingsKey.dashIP) private var ip = "192.168.1.1"
    @AppStorage(SettingsKey.dashMode) private var mode = "auto"
    @AppStorage(SettingsKey.dashFPS) private var fps = 4
    @AppStorage(SettingsKey.dashSafeInset) private var safeInset = 14.0
    @AppStorage(SettingsKey.dashReplyCommands) private var replyCommands = false
    @AppStorage(SettingsKey.dashHostname) private var hostname = "iPhone"
    @AppStorage(SettingsKey.dashEncoder) private var encoderMode = "software"
    @AppStorage(SettingsKey.dashVideoKbps) private var videoKbps = 500
    @AppStorage(SettingsKey.dashMapTiles) private var mapTiles = true
    @State private var tileCacheText = ""

    @State private var preview: UIImage?
    @State private var captionFor: DashImage?
    @State private var captionText = ""
    private let previewTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        List {
            Section {
                HStack {
                    Circle().fill(dash.isConnected ? .green : (dash.isActive ? .orange : .gray)).frame(width: 12, height: 12)
                    Text(dash.state.rawValue).font(.headline)
                    Spacer()
                    if dash.isActive {
                        Button("Disconnect", role: .destructive) { dash.disconnect() }
                    } else {
                        Button("Connect") { dash.connect(routeTitle: model.activeStops.last ?? "RideDeck") }
                            .buttonStyle(.borderedProminent)
                    }
                }
                if let message = dash.message {
                    Text(message).font(.footnote).foregroundStyle(.orange)
                }
                if dash.isConnected {
                    LabeledContent("Video", value: dash.videoStatus)
                    LabeledContent("Frames sent", value: "\(dash.framesSent)")
                }
            } footer: {
                Text("1. Dash: Settings → Appearance → Screen Type → Digital, then switch on the dash Wi-Fi.\n2. iPhone Settings → Wi-Fi → join RE_xxxx (password 12345678).\n3. Come back here and tap Connect.")
            }

            Section("What the dash shows") {
                Picker("Screen", selection: $dash.screen) {
                    ForEach(DashScreen.allCases) { s in Label(s.title, systemImage: s.symbol).tag(s) }
                }
                Toggle("Show alignment grid", isOn: $dash.showGrid)
                VStack(alignment: .leading, spacing: 6) {
                    if let preview {
                        Image(uiImage: preview)
                            .resizable()
                            .aspectRatio(526.0 / 300.0, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    Text("Live preview of the 526×300 picture sent to the dash. Use the joystick left/right to switch screens while riding.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading) {
                    Text("Safe-area margin: \(Int(safeInset)) px")
                    Slider(value: $safeInset, in: 0...60, step: 2)
                }
            }

            Section {
                ForEach(images) { image in
                    HStack {
                        if let data = image.imageData, let ui = UIImage(data: data) {
                            Image(uiImage: ui).resizable().scaledToFill()
                                .frame(width: 88, height: 50).clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        Text(image.caption.isEmpty ? "No caption" : image.caption)
                            .foregroundStyle(image.caption.isEmpty ? .secondary : .primary)
                        Spacer()
                        Button {
                            captionFor = image
                            captionText = image.caption
                        } label: { Image(systemName: "character.cursor.ibeam") }
                        .buttonStyle(.borderless)
                    }
                }
                .onDelete { idx in for i in idx { context.delete(images[i]) } }
                PhotoPickerButton(maxDimension: 1052, onPick: { data in
                    context.insert(DashImage(imageData: data))
                }) {
                    Label("Add image", systemImage: "plus")
                }
                if dash.screen == .images {
                    Button("Next image") { dash.nextImage() }
                }
            } header: {
                Text("My images")
            } footer: {
                Text("Shown on the \"My images\" screen. Press the joystick down to flip through them.")
            }

            Section {
                TextField("Dash Wi-Fi name, e.g. RE_1234_250101", text: $ssid)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Dash IP", text: $ip)
                    .keyboardType(.numbersAndPunctuation)
                Picker("Connection", selection: $mode) {
                    Text("Automatic").tag("auto")
                    Text("Broadcast").tag("broadcast")
                    Text("Direct").tag("unicast")
                }
                Stepper("Frame rate: \(fps) fps", value: $fps, in: 2...12)
                TextField("Name shown on dash", text: $hostname)
                Toggle("Answer extra dash commands", isOn: $replyCommands)
            } header: {
                Text("Connection settings")
            } footer: {
                Text("The Wi-Fi name must match exactly – it is part of the pairing handshake. 4 fps is what the official app uses; drop back to 4 if the dash flickers. Try \"Answer extra dash commands\" if your firmware won't stay connected.")
            }

            Section {
                Picker("Video encoder", selection: $encoderMode) {
                    Text("Software (works locked)").tag("software")
                    Text("Hardware").tag("hardware")
                }
                if encoderMode == "software" {
                    Stepper("Video quality: \(videoKbps) kbit/s", value: $videoKbps, in: 200...1500, step: 100)
                }
                Toggle("Google map on the dash", isOn: $mapTiles)
                if !tileCacheText.isEmpty {
                    LabeledContent("Downloaded map", value: tileCacheText)
                }
                Button("Delete downloaded map", role: .destructive) {
                    MapTileStore.shared.clearCache()
                    tileCacheText = MapTileStore.shared.cacheSizeText()
                }
            } header: {
                Text("Video & map")
            } footer: {
                Text("The software encoder keeps the dash picture running with the phone locked in your pocket. The hardware encoder uses a little less battery but iOS pauses it when the screen locks. Lower the quality if the dash picture stutters. When navigation starts, map tiles along the route are downloaded (needs \"Map Tiles API\" on your Google key). Changes apply on the next connect.")
            }

            Section("Troubleshooting") {
                Button("Run protocol self-test") { dash.runSelfTest() }
                NavigationLink("Connection log") { DashLogView() }
            }
        }
        .navigationTitle("Himalayan dash")
        .onAppear {
            preview = dash.previewImage()
            tileCacheText = MapTileStore.shared.cacheSizeText()
        }
        .onReceive(previewTimer) { _ in preview = dash.previewImage() }
        .alert("Caption", isPresented: Binding(get: { captionFor != nil }, set: { if !$0 { captionFor = nil } })) {
            TextField("Caption", text: $captionText)
            Button("Save") { captionFor?.caption = captionText; captionFor = nil }
            Button("Cancel", role: .cancel) { captionFor = nil }
        }
    }
}

struct DashLogView: View {
    @EnvironmentObject private var log: DashLog
    @State private var exportURL: URL?

    var body: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(Array(log.lines.enumerated()), id: \.offset) { index, line in
                    Text(line)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                        .id(index)
                }
            }
            .listStyle(.plain)
            .onChange(of: log.lines.count) { _, count in
                if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
            }
        }
        .navigationTitle("Connection log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let exportURL {
                    ShareLink(item: exportURL) { Image(systemName: "square.and.arrow.up") }
                }
                Button("Clear") { log.clear() }
            }
        }
        .onAppear { exportURL = log.exportFile() }
        .onChange(of: log.lines.count) { _, _ in exportURL = log.exportFile() }
    }
}
