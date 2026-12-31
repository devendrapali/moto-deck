import SwiftUI

/// Every dash test and diagnostic in one place, in the order they are usually run on the bike,
/// each with a short note on what it does and how to use it.
struct DashTestsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var dash: DashController

    @AppStorage(SettingsKey.dashSafeInset) private var safeInset = AppSettings.defaultSafeInset
    @State private var selfTest: [String] = []
    @State private var selfTestAlert = false

    var body: some View {
        List {
            connectionSection
            selfTestSection
            clockSection
            gridSection
            iconCheckSection
            goldBarSection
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
            Text("Tests marked \"needs the dash\" work only while connected. Every connection is saved as its own log, so you can read or share it after the tests.")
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
                what: "Moto Deck sends this phone's time to the dash every time it connects. The button sends it again without reconnecting.",
                steps: [
                    "Before connecting, note the time on the dash clock.",
                    "Connect, and check the dash clock still shows the right time.",
                    "Wrong? Tap \"Send phone time\" and look again.",
                ],
                needsDash: true)
            Button("Send phone time") { dash.sendPhoneTime() }
                .disabled(!dash.isConnected)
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

    // MARK: 4. Turn icons

    private var iconCheckSection: some View {
        Section {
            TestInfo(
                what: "Shows the 16 turn icons Moto Deck uses (left, right, roundabouts, U-turns…), 3 s each with the name drawn on the dash picture (about 50 s).",
                steps: [
                    "Start the check and compare each name with the icon in the turn bubble.",
                    "Use Previous / Next to look at one again.",
                ],
                needsDash: true)
            if dash.iconTestCode == nil {
                Button("Check chosen icons") { dash.startIconCheck() }
                    .disabled(!dash.isConnected)
            } else {
                iconTestControls
            }
        } header: {
            Text("4. Check turn icons")
        } footer: {
            Text("Roundabout icons follow the \"Traffic drives on the left\" switch on the main dash page.")
        }
    }

    @ViewBuilder
    private var iconTestControls: some View {
        if let code = dash.iconTestCode {
            LabeledContent(dash.iconTestName ?? "Turn icon", value: String(format: "0x%02X (%d)", code, code))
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

    // MARK: 5. Gold bar

    private var goldBarSection: some View {
        Section {
            TestInfo(
                what: "After you move the joystick, the dash writes \"ZOOM\" where the battery, clock and temperature were. This tries ways to keep them. Use it only while parked.",
                steps: [
                    "On the bike, press Back and open Navigation again, so the battery, clock and temperature show.",
                    "Pick a choice below.",
                    "Move the joystick right, wait 3 seconds, then left. Look at the gold bar, and check that each press moves one screen.",
                    "Do the same for the next choice, then go back to Normal.",
                    "Something looks odd? Pick Normal, then disconnect and connect again.",
                ],
                needsDash: true)
            ForEach(GoldBarTest.allCases) { item in
                Button { dash.goldBarTest = item } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).foregroundStyle(Color.primary)
                            Text(item.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if dash.goldBarTest == item {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                        }
                    }
                }
            }
        } header: {
            Text("5. Gold bar after joystick")
        } footer: {
            Text("Goes back to Normal by itself when the app restarts.")
        }
    }

    // MARK: 6. Logs

    private var logsSection: some View {
        Section {
            TestInfo(
                what: "Every connection is saved as its own dated log, including test results, the route's turns and any errors. Older logs are under Saved logs.",
                steps: ["After the ride, open the log and tap Share or Copy."],
                needsDash: false)
            NavigationLink("Connection log") { DashLogView() }
        } header: {
            Text("6. Connection logs")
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
