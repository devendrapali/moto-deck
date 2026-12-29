import SwiftUI

/// Dash → Advanced: options that rarely need changing, for dashes or
/// firmware that behave differently from the one this was built with.
struct DashAdvancedView: View {
    @AppStorage(SettingsKey.dashMode) private var mode = "auto"
    @AppStorage(SettingsKey.dashIP) private var ip = "192.168.1.1"
    @AppStorage(SettingsKey.dashHostname) private var hostname = "iPhone"
    @AppStorage(SettingsKey.dashReplyCommands) private var replyCommands = false
    @AppStorage(SettingsKey.dashEncoder) private var encoderMode = "software"

    private var isStandard: Bool {
        mode == "auto" && ip == "192.168.1.1" && hostname == "iPhone" && !replyCommands && encoderMode == "software"
    }

    var body: some View {
        List {
            Section {
                Picker("Connection", selection: $mode) {
                    Text("Automatic (direct)").tag("auto")
                    Text("Broadcast").tag("broadcast")
                    Text("Direct").tag("unicast")
                }
                LabeledContent("Dash IP") {
                    TextField("192.168.1.1", text: $ip)
                        .keyboardType(.numbersAndPunctuation)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Name shown on dash") {
                    TextField("iPhone", text: $hostname)
                        .multilineTextAlignment(.trailing)
                }
                Toggle("Answer extra dash commands", isOn: $replyCommands)
            } header: {
                Text("Connection")
            } footer: {
                Text("Try Broadcast only if pairing never starts. Try \"Answer extra dash commands\" if your firmware won't stay connected.")
            }
            Section {
                Picker("Video encoder", selection: $encoderMode) {
                    Text("Software (works locked)").tag("software")
                    Text("Hardware").tag("hardware")
                }
            } header: {
                Text("Video")
            } footer: {
                Text("The software encoder keeps the dash picture running with the phone locked in your pocket. The hardware encoder uses a little less battery but iOS pauses it when the screen locks.")
            }
            Section {
                Button("Back to the standard values") {
                    mode = "auto"
                    ip = "192.168.1.1"
                    hostname = "iPhone"
                    replyCommands = false
                    encoderMode = "software"
                }
                .disabled(isStandard)
            } footer: {
                Text("Changes apply the next time you connect.")
            }
        }
        .navigationTitle("Advanced")
    }
}
