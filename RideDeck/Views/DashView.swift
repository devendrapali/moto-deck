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
    @AppStorage(SettingsKey.dashKmFormat) private var kmFormat = BubbleKmFormat.km.rawValue
    @AppStorage(SettingsKey.leftHandTraffic) private var leftHandTraffic = true
    @State private var tileCacheText = ""
    @State private var iconTestSeconds = 1.5

    @State private var preview: UIImage?
    @State private var captionFor: DashImage?
    @State private var captionText = ""
    @State private var selfTest: [String] = []
    @State private var selfTestAlert = false
    private let previewTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        List {
            statusSection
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
            } header: {
                Text("Connection settings")
            } footer: {
                Text("The Wi-Fi name must match exactly – it is part of the pairing handshake. Tip: in iPhone Settings → Wi-Fi, turn Auto-Join off for public hotspots along your route so the phone stays on the dash Wi-Fi. If the bike is switched off or the phone loses the dash Wi-Fi, Moto Deck notices within about 10 seconds and reconnects by itself for up to 20 minutes. 4 fps is what the official app uses; drop back to 4 if the dash flickers. Try \"Answer extra dash commands\" if your firmware won't stay connected.")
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
                Text("The software encoder keeps the dash picture running with the phone locked in your pocket. The hardware encoder uses a little less battery but iOS pauses it when the screen locks. Lower the quality if the dash picture stutters. Map look \"Auto\" shows the light map from sunrise to sunset and the dark map at night, like the dash's own auto mode (the dash uses a light sensor the app can't read, so in tunnels or heavy cloud they may differ for a while). When navigation starts, map tiles along the route are downloaded – in Auto both looks (needs \"Map Tiles API\" on your Google key). Changes apply on the next connect.")
            }

            distanceSection
            clockSection
            iconTestSection
            troubleshootingSection
        }
        .navigationTitle("Himalayan dash")
        .onAppear {
            preview = dash.previewImage()
            tileCacheText = MapTileStore.shared.cacheSizeText()
        }
        .onReceive(previewTimer) { _ in preview = dash.previewImage() }
        .alert(selfTestTitle, isPresented: $selfTestAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(selfTestMessage)
        }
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
        } footer: {
            Text("1. Dash: Settings → Appearance → Screen Type → Digital, then switch on the dash Wi-Fi.\n2. iPhone Settings → Wi-Fi → join RE_xxxx (password 12345678).\n3. Come back here and tap Connect.")
        }
    }

    private var displaySection: some View {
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
                Text("Live preview of the 526×300 picture sent to the dash. The darkened parts are hidden by the round screen and the dash's own turn bubble. Use the joystick left/right to switch screens while riding.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading) {
                Text("Safe-area margin: \(Int(safeInset)) px")
                Slider(value: $safeInset, in: 0...60, step: 2)
                Text("Turn on the alignment grid while connected: if the green circle is cut off on the dash, raise the margin; if there's room around it, lower it.")
                    .font(.caption).foregroundStyle(.secondary)
                if safeInset != AppSettings.defaultSafeInset {
                    Button("Reset to \(Int(AppSettings.defaultSafeInset)) px") { safeInset = AppSettings.defaultSafeInset }
                        .font(.footnote)
                }
            }
        }
    }

    private var imagesSection: some View {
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
    }

    private var distanceSection: some View {
        Section {
            Picker("Format", selection: $kmFormat) {
                ForEach(BubbleKmFormat.allCases) { Text($0.title).tag($0.rawValue) }
            }
            if let step = dash.distanceTestStep, step < DashController.distanceTestSteps.count {
                let test = DashController.distanceTestSteps[step]
                LabeledContent("Testing", value: "\(test.format.letter), \(test.meters >= 1000 ? "1.7 km" : "650 m")")
                Button("Stop test", role: .destructive) { dash.stopDistanceTest() }
            } else {
                Button("Start distance format test") { dash.startDistanceTest() }
                    .disabled(!dash.isConnected)
            }
        } header: {
            Text("Turn distance over 1 km")
        } footer: {
            Text("In plain metres the dash's turn bubble stops at 999 m. The test shows formats A to D on the dash, each with 1.7 km and then 650 m, 3 s each (about 25 s). Film the bubble, then pick the letter whose bubble read \"1.7 km\" and \"650 m\" correctly. Takes effect at once.")
        }
    }

    private var clockSection: some View {
        Section {
            ForEach(K1G.ClockLayout.allCases) { layout in
                Button("Send phone time – \(layout.title)") { dash.sendClockTest(layout) }
                    .disabled(!dash.isConnected)
            }
        } header: {
            Text("Dash clock test")
        } footer: {
            Text("Experimental. Sends this phone's time to the dash once. Tap Layout 1, look at the dash clock, then try Layout 2 if it is still wrong. Note which one showed the right time. If the clock goes wrong, set it again on the bike or with the Royal Enfield app.")
        }
    }

    private var iconTestSection: some View {
        Section {
            Toggle("Traffic drives on the left", isOn: $leftHandTraffic)
            if let code = dash.iconTestCode {
                LabeledContent(dash.iconTestName ?? "Sending code", value: String(format: "0x%02X (%d)", code, code))
                HStack {
                    Button("Previous") { dash.stepIconTest(-1) }
                    Spacer()
                    Button("Stop", role: .destructive) { dash.stopIconTest() }
                    Spacer()
                    Button("Next") { dash.stepIconTest(1) }
                }
                .buttonStyle(.borderless)
            } else {
                Picker("Time per code", selection: $iconTestSeconds) {
                    Text("1.5 s (about 3 min)").tag(1.5)
                    Text("3 s (about 6 min)").tag(3.0)
                }
                Button("Check chosen icons (about 50 s)") { dash.startIconCheck() }
                    .disabled(!dash.isConnected)
                Button("Start turn icon test") { dash.startIconTest(secondsPerCode: iconTestSeconds) }
                    .disabled(!dash.isConnected)
            }
        } header: {
            Text("Turn icons")
        } footer: {
            Text("Moto Deck now sends the matching icon for each turn (read from your icon test video). \"Traffic drives on the left\" picks clockwise roundabout icons (Nepal, India, UK); turn it off where traffic keeps right. \"Check chosen icons\" shows 16 turns for 3 s each with the name on the dash – film it and tell me any that look wrong. The full icon test sends every code 0x00–0x7F (1.5 s each).")
        }
    }

    private var troubleshootingSection: some View {
        Section {
            Button("Run protocol self-test") {
                selfTest = dash.runSelfTest()
                selfTestAlert = true
            }
            ForEach(Array(selfTest.enumerated()), id: \.offset) { _, line in
                Label(line.replacingOccurrences(of: "PASS ", with: "").replacingOccurrences(of: "FAIL ", with: ""),
                      systemImage: line.hasPrefix("PASS") ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .font(.footnote)
                    .foregroundStyle(line.hasPrefix("PASS") ? .green : .red)
            }
            NavigationLink("Connection log") { DashLogView() }
        } header: {
            Text("Troubleshooting")
        } footer: {
            Text("The self-test checks the dash packets against the reference code without connecting. Every connection is saved as its own dated log – share the one from your ride.")
        }
    }

    private var selfTestFailures: Int { selfTest.filter { !$0.hasPrefix("PASS") }.count }

    private var selfTestTitle: String {
        selfTestFailures == 0 ? "Self-test passed" : "Self-test: \(selfTestFailures) failed"
    }

    private var selfTestMessage: String {
        selfTestFailures == 0
            ? "All \(selfTest.count) checks passed. The results are listed under the button and in the connection log."
            : "Some checks failed – see the list under the button, and share the connection log."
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
