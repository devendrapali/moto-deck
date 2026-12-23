import SwiftUI

/// Every dash test and diagnostic in one place, in the order they are usually run on the bike,
/// each with a short note on what it does and how to use it.
struct DashTestsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var dash: DashController

    @AppStorage(SettingsKey.dashSafeInset) private var safeInset = AppSettings.defaultSafeInset
    @AppStorage(SettingsKey.dashKmFormat) private var kmFormat = BubbleKmFormat.km.rawValue
    @AppStorage(SettingsKey.leftHandTraffic) private var leftHandTraffic = true
    @State private var iconTestSeconds = 1.5
    @State private var selfTest: [String] = []
    @State private var selfTestAlert = false

    var body: some View {
        List {
            connectionSection
            selfTestSection
            clockSection
            gridSection
            distanceSection
            iconCheckSection
            iconTestSection
            logsSection
        }
        .navigationTitle("Tests & logs")
        .alert(selfTestTitle, isPresented: $selfTestAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(selfTestMessage)
        }
    }

    // MARK: Connection

    private var connectionSection: some View {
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
        } footer: {
            Text("Tests marked \"needs the dash\" work only while connected. Every connection is saved as its own log, so you can send it to me after the tests.")
        }
    }

    // MARK: 1. Self-test

    private var selfTestSection: some View {
        Section {
            TestInfo(
                what: "Checks the packets Moto Deck builds against the reference code, plus the encryption and the video encoder. Nothing is sent to the bike.",
                steps: ["Tap the button. Every line should be green."],
                needsDash: false)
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
        } header: {
            Text("1. Protocol self-test")
        }
    }

    // MARK: 2. Clock

    private var clockSection: some View {
        Section {
            TestInfo(
                what: "Moto Deck now sends this phone's time to the dash every time it connects (the old copied packet set the clock to 02:51). The button sends it again without reconnecting.",
                steps: [
                    "Before connecting, note the time on the dash clock.",
                    "Connect, and check the dash clock still shows the right time.",
                    "Wrong? Tap \"Send phone time\" and look again.",
                    "Tell me what the clock showed.",
                ],
                needsDash: true)
            Button("Send phone time") { dash.sendPhoneTime() }
                .disabled(!dash.isConnected)
            DisclosureGroup("Older guesses (0A 02 – did nothing)") {
                ForEach(K1G.ClockLayout.allCases) { layout in
                    Button("Send phone time – \(layout.title)") { dash.sendClockTest(layout) }
                        .disabled(!dash.isConnected)
                }
            }
        } header: {
            Text("2. Dash clock")
        }
    }

    // MARK: 3. Alignment grid

    private var gridSection: some View {
        Section {
            TestInfo(
                what: "Draws a green circle and grid over the dash picture to check that nothing is cut off by the round screen.",
                steps: [
                    "Turn on the grid and look at the dash.",
                    "If the green circle is cut off, raise the margin; if there is room around it, lower it.",
                    "Turn the grid off when done.",
                ],
                needsDash: true)
            Toggle("Show alignment grid", isOn: $dash.showGrid)
            VStack(alignment: .leading) {
                Text("Safe-area margin: \(Int(safeInset)) px")
                Slider(value: $safeInset, in: 0...60, step: 2)
                if safeInset != AppSettings.defaultSafeInset {
                    Button("Reset to \(Int(AppSettings.defaultSafeInset)) px") { safeInset = AppSettings.defaultSafeInset }
                        .font(.footnote)
                        .buttonStyle(.borderless)
                }
            }
        } header: {
            Text("3. Alignment grid")
        }
    }

    // MARK: 4. Distance format

    private var distanceSection: some View {
        Section {
            TestInfo(
                what: "In plain metres the turn bubble stops at 999 m. This shows formats A to D, each with 1.7 km and then 650 m, 3 s each (about 25 s). A is confirmed to work and is the default.",
                steps: [
                    "Start the test and film the turn bubble.",
                    "Pick the letter whose bubble read \"1.7 km\" and \"650 m\". It takes effect at once.",
                ],
                needsDash: true)
            if let step = dash.distanceTestStep, step < DashController.distanceTestSteps.count {
                let test = DashController.distanceTestSteps[step]
                LabeledContent("Testing", value: "\(test.format.letter), \(test.meters >= 1000 ? "1.7 km" : "650 m")")
                Button("Stop test", role: .destructive) { dash.stopDistanceTest() }
            } else {
                Button("Start distance format test") { dash.startDistanceTest() }
                    .disabled(!dash.isConnected)
            }
            Picker("Format used", selection: $kmFormat) {
                ForEach(BubbleKmFormat.allCases) { Text($0.title).tag($0.rawValue) }
            }
        } header: {
            Text("4. Turn distance format")
        }
    }

    // MARK: 5. Chosen icons

    private var iconCheckSection: some View {
        Section {
            TestInfo(
                what: "Shows the 16 turn icons Moto Deck uses (left, right, roundabouts, U-turns…), 3 s each with the name drawn on the dash picture (about 50 s).",
                steps: [
                    "Start the check and film the dash.",
                    "Tell me any name whose icon looks wrong.",
                ],
                needsDash: true)
            Toggle("Traffic drives on the left", isOn: $leftHandTraffic)
            if dash.iconTestCode == nil {
                Button("Check chosen icons") { dash.startIconCheck() }
                    .disabled(!dash.isConnected)
            } else {
                iconTestControls
            }
        } header: {
            Text("5. Check turn icons")
        } footer: {
            Text("\"Traffic drives on the left\" picks clockwise roundabout icons (Nepal, India, UK). Turn it off where traffic keeps right.")
        }
    }

    // MARK: 6. Full icon test

    private var iconTestSection: some View {
        Section {
            TestInfo(
                what: "Sends every icon code the dash knows (0x00–0x7F) with the number drawn on the picture. Only needed to find icons that aren't mapped yet.",
                steps: [
                    "Start the test and film the whole run.",
                    "Use Previous / Next to step through codes by hand.",
                ],
                needsDash: true)
            if dash.iconTestCode == nil {
                Picker("Time per code", selection: $iconTestSeconds) {
                    Text("1.5 s (about 3 min)").tag(1.5)
                    Text("3 s (about 6 min)").tag(3.0)
                }
                Button("Start full turn icon test") { dash.startIconTest(secondsPerCode: iconTestSeconds) }
                    .disabled(!dash.isConnected)
            } else {
                iconTestControls
            }
        } header: {
            Text("6. Full turn icon test")
        }
    }

    @ViewBuilder
    private var iconTestControls: some View {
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
        }
    }

    // MARK: 7. Logs

    private var logsSection: some View {
        Section {
            TestInfo(
                what: "Every connection is saved as its own dated log, including test results, the route's turns and any errors. Older logs are under Saved logs.",
                steps: ["After the ride, open the log and tap Share or Copy."],
                needsDash: false)
            NavigationLink("Connection log") { DashLogView() }
        } header: {
            Text("7. Logs to send me")
        }
    }

    // MARK: Self-test alert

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

/// "What it does" plus numbered steps, shown at the top of each test.
private struct TestInfo: View {
    let what: String
    let steps: [String]
    let needsDash: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(needsDash ? "Needs the dash" : "No dash needed",
                  systemImage: needsDash ? "wifi" : "iphone")
                .font(.caption.weight(.semibold))
                .foregroundStyle(needsDash ? .orange : .green)
            Text(what).font(.footnote)
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(index + 1).").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    Text(step).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
