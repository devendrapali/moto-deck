import SwiftUI
import SwiftData
import UIKit

/// The options of one dash screen (Dash → What the dash shows → "… options").
/// To give a screen options, add it to `title(for:)` and `body`.
struct DashScreenOptionsView: View {
    /// Fixed when the page opens: the joystick may switch the dash to another
    /// screen meanwhile, and that must not swap this page.
    @State private var screen: DashScreen

    init(screen: DashScreen) {
        _screen = State(initialValue: screen)
    }

    /// Name of the options page; nil when the screen has nothing to set.
    static func title(for screen: DashScreen) -> String? {
        switch screen {
        case .navigation, .greeting: return nil   // the greeting has its own row on the Dash page
        case .routeSketch: return "Map options"
        case .stats: return "Ride stats options"
        case .images: return "My images options"
        }
    }

    var body: some View {
        switch screen {
        case .navigation, .greeting: EmptyView()
        case .routeSketch: DashMapSettingsView()
        case .stats: DashStatsSettingsView()
        case .images: DashImagesSettingsView()
        }
    }
}

// MARK: Map

struct DashMapSettingsView: View {
    @AppStorage(SettingsKey.dashMapTiles) private var mapTiles = true
    @AppStorage(SettingsKey.dashMapTheme) private var mapTheme = "auto"
    @AppStorage(SettingsKey.dashTraffic) private var traffic = false
    @AppStorage(SettingsKey.dashNearestFuel) private var nearestFuel = true
    @AppStorage(SettingsKey.lowRangeKm) private var lowRangeKm = 40
    @State private var tileCacheText = ""

    var body: some View {
        List {
            Section {
                Toggle("Google map on the dash", isOn: $mapTiles)
                Picker("Map look", selection: $mapTheme) {
                    Text("Auto (day / night)").tag("auto")
                    Text("Dark").tag("dark")
                    Text("Light").tag("light")
                }
            } footer: {
                Text("Map look \"Auto\" shows the light map from sunrise to sunset and the dark map at night, like the dash's own auto mode (the dash uses a light sensor the app can't read, so in tunnels or heavy cloud they may differ for a while).")
            }
            if mapTiles {
                Section {
                    Toggle("Show traffic on the dash", isOn: $traffic)
                    if traffic {
                        TimelineView(.periodic(from: .now, by: 2)) { _ in
                            LabeledContent("Traffic", value: TrafficTileStore.shared.status)
                        }
                    }
                } footer: {
                    Text("Draws Google's live traffic colours over the route. It needs mobile data and is refreshed about every 5 minutes; without signal the colours disappear within 10 minutes and the normal map stays. Traffic counts as map tiles in Google usage and stops by itself at \(TrafficTileStore.monthlyStop.formatted()) tiles a month.")
                }
            }
            Section {
                Toggle("Nearest fuel station when low", isOn: $nearestFuel)
            } footer: {
                Text((lowRangeKm == 0 ? "Your low fuel range alert is off, so this never shows. Set it under Connection settings on the Himalayan dash page. " : "Shows only when the dash's fuel range is \(lowRangeKm) km or less (your low fuel range alert). ")
                     + "The arrow points to the station as seen from your bike: up is ahead, down is behind. The distance is a straight line, so the road can be longer, and Google may not know every station or whether it has fuel. Needs mobile data; it uses a few place searches from Google's free allowance.")
            }
            Section {
                if !tileCacheText.isEmpty {
                    LabeledContent("Downloaded map", value: tileCacheText)
                }
                MapKeepDaysPicker()
                Button("Delete downloaded map", role: .destructive) {
                    MapTileStore.shared.clearCache()
                    tileCacheText = MapTileStore.shared.cacheSizeText()
                }
            } footer: {
                Text("When navigation starts, map tiles along the route are downloaded – in Auto both looks (needs \"Map Tiles API\" on your Google key).")
            }
        }
        .navigationTitle("Map options")
        .onAppear { tileCacheText = MapTileStore.shared.cacheSizeText() }
    }
}

// MARK: My images

struct DashImagesSettingsView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var dash: DashController
    @Query(sort: [SortDescriptor(\DashImage.sortOrder), SortDescriptor(\DashImage.createdAt)])
    private var images: [DashImage]
    @AppStorage(SettingsKey.dashCaptionPlace) private var place = CaptionPlace.bottomRight.rawValue

    @State private var captionFor: DashImage?
    @State private var cropFor: DashImage?
    @State private var captionText = ""

    var body: some View {
        List {
            Section {
                ForEach(images) { image in row(image) }
                    .onDelete { idx in for i in idx { context.delete(images[i]) } }
                    .onMove(perform: move)
                PhotoPickerButton(maxDimension: 1052, onPick: { data in
                    let image = DashImage(imageData: data)
                    context.insert(image)
                    saveOrder(images.filter { $0 !== image } + [image])
                }) {
                    Label("Add image", systemImage: "plus")
                }
            } header: {
                Text("Pictures")
            } footer: {
                Text("Tap a picture (or the crop button) to zoom and move it, so the right part shows on the round screen. The text button changes its caption. Swipe left to delete. To change the order, tap Edit at the top right and drag the handles. While riding, press the joystick down to flip through them in this order.")
            }

            if let shown = dash.shownImage, let picture = dash.previewMyImage() {
                Section {
                    Image(uiImage: picture)
                        .resizable()
                        .aspectRatio(526.0 / 300.0, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    if shown.count > 1 {
                        Button { dash.nextImage() } label: { NextImageLabel(shown: shown) }
                    }
                } header: {
                    Text("Picture on the dash")
                } footer: {
                    Text("This is the picture the dash shows on its My images screen, with the caption position picked below. The darkened parts are hidden by the round screen and the dash's turn bubble.")
                }
            }

            Section {
                ForEach(CaptionPlace.allCases) { item in
                    Button { place = item.rawValue } label: {
                        HStack {
                            Text(item.title).foregroundStyle(Color.primary)
                            Spacer()
                            if place == item.rawValue {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }
                }
            } header: {
                Text("Caption position")
            } footer: {
                Text("Used for all pictures.")
            }
        }
        .navigationTitle("My images options")
        .toolbar { if images.count > 1 { EditButton() } }
        .sheet(item: $cropFor) { image in DashImageCropView(image: image) }
        .alert("Caption", isPresented: Binding(get: { captionFor != nil }, set: { if !$0 { captionFor = nil } })) {
            TextField("Caption", text: $captionText)
            Button("Save") { captionFor?.caption = captionText; captionFor = nil }
            Button("Cancel", role: .cancel) { captionFor = nil }
        }
    }

    private func row(_ image: DashImage) -> some View {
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

    private func move(from: IndexSet, to: Int) {
        var list = images
        list.move(fromOffsets: from, toOffset: to)
        saveOrder(list)
    }

    /// Numbers all pictures in this order; RootView then sends them to the dash.
    private func saveOrder(_ list: [DashImage]) {
        for (i, image) in list.enumerated() { image.sortOrder = i }
        try? context.save()
    }
}

/// "Next image … 2 of 3", used on the Dash page and in the My images options.
struct NextImageLabel: View {
    let shown: DashController.ShownImage

    var body: some View {
        HStack {
            Label("Next image", systemImage: "arrow.right.circle")
            Spacer()
            Text("\(shown.number) of \(shown.count)").foregroundStyle(.secondary)
        }
    }
}
