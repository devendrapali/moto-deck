import SwiftUI
import UIKit

/// Greeting options: what it says, its own picture, and how readable the
/// text is on that picture.
struct DashGreetingSettingsView: View {
    @EnvironmentObject private var dash: DashController
    @AppStorage(SettingsKey.dashGreetingOnConnect) private var onConnect = true
    @AppStorage(SettingsKey.dashGreetingCustom) private var custom = false
    @AppStorage(SettingsKey.dashGreetingText) private var customText = ""
    @AppStorage(SettingsKey.dashGreetingName) private var name = ""
    @AppStorage(SettingsKey.dashGreetingColor) private var colorHex = DashGreeting.defaultColor
    @AppStorage(SettingsKey.dashGreetingOpacity) private var opacity = DashGreeting.defaultOpacity
    @AppStorage(SettingsKey.dashGreetingOutline) private var outline = true
    @AppStorage(SettingsKey.dashGreetingCrop) private var crop = DashImageCrop.standard.text
    @State private var adjusting = false

    var body: some View {
        List {
            Section {
                Toggle("Show when the dash connects", isOn: $onConnect)
            } footer: {
                Text("Shows for \(Int(DashGreeting.connectSeconds)) seconds after you connect, then the dash goes to the screen you picked. It isn't one of the joystick's screens, and it doesn't show when the dash reconnects by itself or when you're already riding.")
            }

            Section {
                Image(uiImage: dash.previewGreeting())
                    .resizable()
                    .aspectRatio(526.0 / 300.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } footer: {
                Text("The darkened parts are hidden by the round screen and the dash's turn bubble.")
            }

            Section {
                Picker("Greeting", selection: $custom) {
                    Text("Automatic").tag(false)
                    Text("My own text").tag(true)
                }
                .pickerStyle(.segmented)
                if custom {
                    TextField("Greeting, e.g. Ride safe", text: $customText)
                }
                TextField("Name (empty = your bike's name)", text: $name)
            } header: {
                Text("Text")
            } footer: {
                Text(custom ? "Leave the greeting empty to show only the name."
                            : "Automatic follows the clock: Good morning from 5 AM, Good afternoon from 12 PM, Good evening from 5 PM.")
            }

            Section {
                PhotoPickerButton(maxDimension: 1052, onPick: pick) {
                    Label(dash.hasGreetingImage ? "Change picture" : "Choose picture", systemImage: "photo")
                }
                if dash.hasGreetingImage {
                    Button { adjusting = true } label: { Label("Zoom and move", systemImage: "crop") }
                    Button(role: .destructive, action: remove) { Label("Remove picture", systemImage: "trash") }
                }
            } header: {
                Text("Picture")
            } footer: {
                Text("One picture, only for the greeting. My images stays separate. Without a picture the background is plain.")
            }

            Section {
                ColorPicker("Overlay colour", selection: overlayColor, supportsOpacity: false)
                VStack(alignment: .leading) {
                    Text("Overlay strength: \(Int((opacity * 100).rounded())) %")
                    Slider(value: $opacity, in: 0...DashGreeting.maxOpacity, step: 0.05) { Text("Overlay strength") }
                }
                Toggle("Black outline around the text", isOn: $outline)
            } header: {
                Text("Make the text easy to read")
            } footer: {
                Text("The overlay is a layer of colour between the picture and the text.")
            }
        }
        .navigationTitle("Greeting")
        .sheet(isPresented: $adjusting) {
            DashImageCropView(imageData: try? Data(contentsOf: FileStore.url(DashGreeting.imageFile)),
                              crop: DashImageCrop(text: crop), frame: { [dash] picture in
                var d = DashFrameData()
                d.screen = .greeting
                d.greeting = dash.greeting(with: picture)
                return d
            }, onSave: { newCrop in
                crop = newCrop.text
                dash.reloadGreeting()
            })
        }
    }

    private var overlayColor: Binding<Color> {
        Binding(get: { Color(uiColor: DashGreeting.color(hex: colorHex)) },
                set: { colorHex = DashGreeting.hex(UIColor($0)) })
    }

    private func pick(_ data: Data) {
        FileStore.save(data, as: DashGreeting.imageFile)
        crop = DashImageCrop.standard.text
        dash.reloadGreeting()
    }

    private func remove() {
        FileStore.save(nil, as: DashGreeting.imageFile)
        crop = DashImageCrop.standard.text
        dash.reloadGreeting()
    }
}

/// Which screens the pickers and the joystick offer.
struct DashScreensOnOffView: View {
    @EnvironmentObject private var dash: DashController

    var body: some View {
        List {
            Section {
                ForEach(DashScreen.allCases) { item in
                    let isOn = dash.screens.contains(item)
                    Toggle(isOn: Binding(get: { isOn }, set: { dash.setScreen(item, on: $0) })) {
                        Label(item.title, systemImage: item.symbol)
                    }
                    .disabled(isOn && dash.screens.count == 1)
                }
            } footer: {
                Text("Screens you switch off are skipped by the joystick and hidden from the lists. Their settings are kept. At least one stays on. With Map off, starting navigation leaves the dash on the screen you picked.")
            }
        }
        .navigationTitle("Screens on / off")
    }
}
