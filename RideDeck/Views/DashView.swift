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
    @AppStorage(SettingsKey.dashSafeInset) private var safeInset = AppSettings.defaultSafeInset
    @AppStorage(SettingsKey.dashReplyCommands) private var replyCommands = false
    @AppStorage(SettingsKey.dashHostname) private var hostname = "iPhone"
    @AppStorage(SettingsKey.dashEncoder) private var encoderMode = "software"
    @AppStorage(SettingsKey.dashVideoKbps) private var videoKbps = 500
    @AppStorage(SettingsKey.dashMapTiles) private var mapTiles = true
    @AppStorage(SettingsKey.dashMapTheme) private var mapTheme = "auto"
    @AppStorage(SettingsKey.dashTraffic) private var traffic = false
    @AppStorage(SettingsKey.dashKmFormat) private var kmFormat = BubbleKmFormat.km.rawValue
    @AppStorage(SettingsKey.leftHandTraffic) private var leftHandTraffic = true
    @AppStorage(SettingsKey.dashLostAlert) private var dashLostAlert = true
    @AppStorage(SettingsKey.lowRangeKm) private var lowRangeKm = 40
    @State private var tileCacheText = ""

    @State private var preview: UIImage?
    @State private var captionFor: DashImage?
    @State private var cropFor: DashImage?
    @State private var captionText = ""
    private let previewTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    /// The preview only refreshes while this page is on screen: refreshing it
    /// under a pushed page made that page's menus jump (2026-12-28).
    @State private var onScreen = false

    var body: some View {
        List {
            statusSection
            testsSection
            displaySection
            imagesSection

            Section {
                TextField("Dash Wi-Fi name, e.g. RE_1234_250101", text: $ssid)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Dash IP", text: $ip)
                    .keyboardType(.numbersAndPunctuation)
                Picker("Connection", selection: $mode) {
                    Text("Automatic (direct)").tag("auto")
                    Text("Broadcast").tag("broadcast")
                    Text("Direct").tag("unicast")
                }
                Stepper("Frame rate: \(fps) fps", value: $fps, in: 2...12)
                TextField("Name shown on dash", text: $hostname)
                Toggle("Answer extra dash commands", isOn: $replyCommands)
                Toggle("Alert me when the dash drops", isOn: $dashLostAlert)
                Stepper(lowRangeKm == 0 ? "Low fuel range alert: off" : "Low fuel range alert: \(lowRangeKm) km",
                        value: $lowRangeKm, in: 0...150, step: 10)
            } header: {
                Text("Connection settings")
            } footer: {
                Text("The Wi-Fi name must match exactly – it is part of the pairing handshake. Tip: in iPhone Settings → Wi-Fi, turn Auto-Join off for public hotspots along your route so the phone stays on the dash Wi-Fi. If the bike is switched off or the phone loses the dash Wi-Fi, Moto Deck notices within about 10 seconds and reconnects by itself for up to 20 minutes. 4 fps is what the official app uses; drop back to 4 if the dash flickers. Try \"Answer extra dash commands\" if your firmware won't stay connected. \"Alert me when the dash drops\" sends a lock-screen notification if the dash stays lost for 30 seconds while you are navigating and moving, so you can fix the Wi-Fi at the next stop (needs notifications allowed). \"Low fuel range alert\" sends one notification when the range the dash shows falls to that many km (set 0 to turn it off); it is armed again after you refuel.")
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
                Picker("Map look", selection: $mapTheme) {
                    Text("Auto (day / night)").tag("auto")
                    Text("Dark").tag("dark")
                    Text("Light").tag("light")
                }
                if mapTiles {
                    Toggle("Show traffic on the dash", isOn: $traffic)
                    if traffic { LabeledContent("Traffic", value: TrafficTileStore.shared.status) }
                }
                if !tileCacheText.isEmpty {
                    LabeledContent("Downloaded map", value: tileCacheText)
                }
                MapKeepDaysPicker()
                Button("Delete downloaded map", role: .destructive) {
                    MapTileStore.shared.clearCache()
                    tileCacheText = MapTileStore.shared.cacheSizeText()
                }
            } header: {
                Text("Video & map")
            } footer: {
                Text("The software encoder keeps the dash picture running with the phone locked in your pocket. The hardware encoder uses a little less battery but iOS pauses it when the screen locks. Lower the quality if the dash picture stutters. Map look \"Auto\" shows the light map from sunrise to sunset and the dark map at night, like the dash's own auto mode (the dash uses a light sensor the app can't read, so in tunnels or heavy cloud they may differ for a while). When navigation starts, map tiles along the route are downloaded – in Auto both looks (needs \"Map Tiles API\" on your Google key). \"Show traffic\" draws Google's live traffic colours over the map and a wider route line. It needs mobile data and is refreshed about every 5 minutes; without signal the colours disappear within 10 minutes and the normal map stays. Traffic counts as map tiles in Google usage and stops by itself at \(TrafficTileStore.monthlyStop.formatted()) tiles a month. Encoder and quality changes apply on the next connect.")
            }

            turnBubbleSection
        }
        .navigationTitle("Himalayan dash")
        .onAppear {
            onScreen = true
            preview = dash.previewImage()
            tileCacheText = MapTileStore.shared.cacheSizeText()
        }
        .onReceive(previewTimer) { _ in if onScreen && cropFor == nil { preview = dash.previewImage() } }
        .onDisappear { onScreen = false }
        .sheet(item: $cropFor) { image in DashImageCropView(image: image) }
        .alert("Caption", isPresented: Binding(get: { captionFor != nil }, set: { if !$0 { captionFor = nil } })) {
            TextField("Caption", text: $captionText)
            Button("Save") { captionFor?.caption = captionText; captionFor = nil }
            Button("Cancel", role: .cancel) { captionFor = nil }
        }
    }

    private var statusSection: some View {
        Section {
            HStack {
                Circle().fill(dash.isConnected ? .green : (dash.isActive ? .orange : .gray)).frame(width: 12, height: 12)
                Text(dash.state.rawValue).font(.headline)
                Spacer()
                if dash.isActive {
                    Button("Disconnect", role: .destructive) { dash.disconnect() }
                } else {
                    Button("Connect") { dash.connect(routeTitle: model.activeStops.last ?? "Moto Deck") }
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
            if let range = dash.fuelRange {
                LabeledContent("Fuel range", value: range.text)
            }
        } footer: {
            Text("1. Dash: Settings → Appearance → Screen Type → Digital, then switch on the dash Wi-Fi.\n2. iPhone Settings → Wi-Fi → join RE_xxxx (password 12345678).\n3. Come back here and tap Connect.")
        }
    }

    private var displaySection: some View {
        Section("What the dash shows") {
            Picker("Screen", selection: $dash.screen) {
                ForEach(DashScreen.allCases) { s in Label(s.title, systemImage: s.symbol).tag(s) }
            }
            NavigationLink {
                DashStatsSettingsView()
            } label: {
                Label("Ride stats screen", systemImage: "speedometer")
            }
            VStack(alignment: .leading, spacing: 6) {
                if let preview {
                    Image(uiImage: preview)
                        .resizable()
                        .aspectRatio(526.0 / 300.0, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                Text("Live preview of the 526×300 picture sent to the dash. The darkened parts are hidden by the round screen and the dash's own turn bubble. Use the joystick left/right to switch screens while riding.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var imagesSection: some View {
        Section {
            ForEach(images) { image in
                HStack {
                    if let data = image.imageData, let ui = UIImage(data: data) {
                        Button { cropFor = image } label: {
                            Image(uiImage: ui).resizable().scaledToFill()
                                .frame(width: 88, height: 50).clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.borderless)
                    }
                    Text(image.caption.isEmpty ? "No caption" : image.caption)
                        .foregroundStyle(image.caption.isEmpty ? .secondary : .primary)
                    Spacer()
                    Button { cropFor = image } label: { Image(systemName: "crop") }
                        .buttonStyle(.borderless)
                        .padding(.trailing, 8)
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
            Text("Shown on the \"My images\" screen. Tap a picture (or the crop button) to zoom and move it, so the right part shows on the round screen. Press the joystick down to flip through them.")
        }
    }

    private var testsSection: some View {
        Section {
            NavigationLink {
                DashTestsView()
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Tests & logs", systemImage: "checklist")
                    Text("Self-test, clock, alignment grid, distance format, turn icons, connection logs")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var turnBubbleSection: some View {
        Section {
            Picker("Distance format", selection: $kmFormat) {
                ForEach(BubbleKmFormat.allCases) { Text($0.title).tag($0.rawValue) }
            }
            Toggle("Traffic drives on the left", isOn: $leftHandTraffic)
        } header: {
            Text("Turn bubble")
        } footer: {
            Text("Format A shows \"1.7 km\" and \"650 m\" correctly on the Himalayan 450. \"Traffic drives on the left\" picks clockwise roundabout icons (Nepal, India, UK); turn it off where traffic keeps right. To test these on the dash, open Tests & logs.")
        }
    }
}

struct DashLogView: View {
    @EnvironmentObject private var log: DashLog
    @State private var exportURL: URL?
    @State private var copied = false

    var body: some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    NavigationLink {
                        SavedDashLogsView()
                    } label: {
                        Label("Saved logs (one per connection)", systemImage: "folder")
                    }
                }
                Section("This connection") {
                    if log.lines.isEmpty {
                        Text("Nothing logged yet. Connect to the dash or run the self-test.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(log.lines.enumerated()), id: \.offset) { index, line in
                        Text(line)
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                            .id(index)
                    }
                }
            }
            .onChange(of: log.lines.count) { _, count in
                if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
            }
        }
        .navigationTitle("Connection log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = log.text
                    copied = true
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .disabled(log.lines.isEmpty)
                if let exportURL {
                    ShareLink(item: exportURL) { Image(systemName: "square.and.arrow.up") }
                }
                Button("Clear") { log.clear() }
            }
        }
        .alert("Log copied", isPresented: $copied) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Paste it into a message or email.")
        }
        .onAppear { exportURL = log.exportFile() }
        .onChange(of: log.lines.count) { _, _ in exportURL = log.exportFile() }
    }
}

/// Connection logs saved per connection, newest first.
struct SavedDashLogsView: View {
    @State private var files: [URL] = []

    var body: some View {
        List {
            if files.isEmpty {
                Text("No saved logs yet. A new one starts every time Moto Deck connects to the dash.")
                    .foregroundStyle(.secondary)
            }
            ForEach(files, id: \.self) { file in
                NavigationLink {
                    SavedDashLogView(file: file)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.deletingPathExtension().lastPathComponent)
                        Text(Self.sizeText(file)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { idx in
                for i in idx { try? FileManager.default.removeItem(at: files[i]) }
                files = DashLog.savedLogs()
            }
        }
        .navigationTitle("Saved logs")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { files = DashLog.savedLogs() }
    }

    private static func sizeText(_ file: URL) -> String {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}

struct SavedDashLogView: View {
    let file: URL
    @State private var content = ""
    @State private var copied = false

    var body: some View {
        ScrollView {
            Text(content)
                .font(.system(.caption2, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle(file.deletingPathExtension().lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = content
                    copied = true
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                ShareLink(item: file) { Image(systemName: "square.and.arrow.up") }
            }
        }
        .alert("Log copied", isPresented: $copied) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Paste it into a message or email.")
        }
        .onAppear { content = (try? String(contentsOf: file, encoding: .utf8)) ?? "Couldn't read this log." }
    }
}
