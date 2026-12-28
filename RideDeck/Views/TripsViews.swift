import SwiftUI
import SwiftData
import UIKit
import CoreLocation

struct TripsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Trip.plannedDate) private var trips: [Trip]
    @State private var creating = false
    @State private var demoPath = DemoScreen.path(forTab: 3)

    /// Today and later, soonest first.
    private var upcoming: [Trip] {
        let today = Calendar.current.startOfDay(for: Date())
        return trips.filter { $0.plannedDate >= today }
    }
    /// Before today, most recent first.
    private var past: [Trip] {
        let today = Calendar.current.startOfDay(for: Date())
        return trips.filter { $0.plannedDate < today }.reversed()
    }

    private func rows(_ list: [Trip]) -> some View {
        ForEach(list) { trip in
            NavigationLink { TripDetailView(trip: trip) } label: { TripRow(trip: trip) }
        }
        .onDelete { idx in for i in idx { context.delete(list[i]) } }
    }

    var body: some View {
        NavigationStack(path: $demoPath) {
            List {
                if !upcoming.isEmpty {
                    Section("Upcoming") { rows(upcoming) }
                }
                if !past.isEmpty {
                    Section("Past") { rows(past) }
                }
            }
            .overlay {
                if trips.isEmpty {
                    ContentUnavailableView("Plan your next ride", systemImage: "map",
                                           description: Text("Add stops, then ride it with turn-by-turn on the dash."))
                }
            }
            .navigationTitle("Trips")
            .demoDestinations()
            .toolbar { Button { creating = true } label: { Image(systemName: "plus") } }
            .sheet(isPresented: $creating) {
                NavigationStack { TripEditView(trip: Trip(), isNew: true) }
            }
        }
    }
}

struct TripDetailView: View {
    @EnvironmentObject private var model: AppModel
    @Bindable var trip: Trip
    @AppStorage(SettingsKey.hasDash) private var hasDash = true
    @AppStorage("plannerMapStyle") private var styleRaw = PlannerMapStyle.standard.rawValue
    @State private var editing = false
    @State private var showFullMap = false

    // Offline
    @State private var working = false
    @State private var progress: Double?
    @State private var offlineMessage: String?
    @State private var mapReady: Double?
    @State private var mapExpires: Date?
    @State private var askDownload: SavedRoute?
    @State private var confirmRemove = false

    private var cleanStops: [String] {
        trip.stops.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    private var saved: SavedRoute? { SavedRoute.from(trip.offlineRoute) }
    /// The saved route, only if it still matches the trip's stops.
    private var usableSaved: SavedRoute? {
        guard let saved, saved.stops == cleanStops else { return nil }
        return saved
    }

    var body: some View {
        List {
            mapSection
            routeSection
            if !trip.notes.isEmpty {
                Section("Notes") { Text(trip.notes) }
            }
            rideSection
            offlineSection
        }
        .navigationTitle(trip.name)
        .toolbar { Button("Edit") { editing = true } }
        .sheet(isPresented: $editing) {
            NavigationStack { TripEditView(trip: trip, isNew: false) }
        }
        .task(id: trip.offlineSavedAt) { await refreshMapReady() }
        .confirmationDialog("Download the map for offline?", isPresented: Binding(
            get: { askDownload != nil }, set: { if !$0 { askDownload = nil } }), titleVisibility: .visible) {
            Button("Download map") {
                if let route = askDownload { Task { await downloadMap(route) } }
            }
            Button("Not now", role: .cancel) {}
        } message: {
            Text(askDownload.map(Self.downloadText) ?? "")
        }
        .confirmationDialog("Remove the offline route?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                trip.offlineRoute = nil
                trip.offlineSavedAt = nil
                offlineMessage = nil
            }
        } message: {
            Text("The map tiles stay on the phone until they expire.")
        }
    }

    // MARK: Map

    /// The trip's route on a Google map (Maps SDK – no charge) with its
    /// stops, once a route is saved with the trip (from the planner, or with
    /// "Show the route on a map" – one Google Routes request).
    @ViewBuilder
    private var mapSection: some View {
        if let route = usableSaved, route.lats.count > 1, MapsSDK.configureIfPossible() {
            Section {
                ZStack(alignment: .topTrailing) {
                    tripMap(route)
                        .frame(height: 260)
                    Button {
                        showFullMap = true
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.subheadline.weight(.semibold))
                            .padding(9)
                            .background(.regularMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(10)
                }
                .listRowInsets(EdgeInsets())
                HStack(spacing: 16) {
                    Label(Fmt.km(route.distanceMeters / 1000, digits: 0), systemImage: "road.lanes")
                    Label(Fmt.duration(route.durationSeconds), systemImage: "clock")
                    Spacer()
                }
                .font(.subheadline.weight(.semibold))
            }
            .fullScreenCover(isPresented: $showFullMap) {
                NavigationStack {
                    tripMap(route)
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle(trip.name)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { showFullMap = false } }
                        }
                }
            }
        } else if !cleanStops.isEmpty {
            Section {
                Button {
                    Task { await planRouteForMap() }
                } label: {
                    HStack {
                        Label("Show the route on a map", systemImage: "map")
                        if working { Spacer(); ProgressView() }
                    }
                }
                .disabled(working)
            } footer: {
                Text("Plans the route from where you are now (one Google Routes request) and keeps it with the trip.")
            }
        }
    }

    private func tripMap(_ route: SavedRoute) -> some View {
        RideTrackMapView(track: route.points, style: PlannerMapStyle(rawValue: styleRaw) ?? .standard,
                         stops: viaPins(route), startTitle: "Route start",
                         endTitle: trip.stopNameList.last ?? "Destination")
            .id(trip.offlineSavedAt)        // redraw after the route is saved again
    }

    /// Stops before the destination: their exact position if saved as
    /// "lat, lng", otherwise where that leg of the route ends.
    private func viaPins(_ route: SavedRoute) -> [(CLLocationCoordinate2D, String)] {
        guard trip.stops.count > 1 else { return [] }
        var pins: [(CLLocationCoordinate2D, String)] = []
        for i in 0..<(trip.stops.count - 1) {
            var position = GoogleMapsShare.latLng(trip.stops[i])
            if position == nil, i < route.legEndDistances.count {
                let end: Double = route.legEndDistances[i]
                if let k = route.cumulative.firstIndex(where: { $0 >= end }), k < route.lats.count {
                    position = CLLocationCoordinate2D(latitude: route.lats[k], longitude: route.lngs[k])
                }
            }
            if let position { pins.append((position, "\(i + 1). \(trip.stopName(i))")) }
        }
        return pins
    }

    @MainActor
    private func planRouteForMap() async {
        working = true
        offlineMessage = nil
        defer { working = false }
        do {
            let origin = try await OfflineTrip.currentLocation()
            let route = try await OfflineTrip.planRoute(from: origin, stops: cleanStops)
            trip.offlineRoute = route.data
            trip.offlineSavedAt = Date()
        } catch {
            offlineMessage = error.localizedDescription
        }
    }

    private var routeSection: some View {
        Section("Route") {
            ForEach(Array(trip.stops.enumerated()), id: \.offset) { index, _ in
                HStack {
                    Image(systemName: index == trip.stops.count - 1 ? "mappin.circle.fill" : "\(index + 1).circle")
                        .foregroundStyle(index == trip.stops.count - 1 ? .red : .orange)
                    Text(trip.stopName(index))
                }
            }
            if trip.stops.isEmpty {
                Text("No stops yet – tap Edit.").foregroundStyle(.secondary)
            }
        }
    }

    private var rideSection: some View {
        Section {
            Button {
                Task {
                    await model.startRide(stops: trip.stops, names: trip.stopNameList, offline: usableSaved?.planned,
                                          navigate: true, connectDash: hasDash)
                    model.selectedTab = 1
                }
            } label: {
                Label(hasDash ? "Ride it now with the dash" : "Ride it now", systemImage: "play.fill")
            }
            .disabled(trip.stops.isEmpty || model.isRiding)

            if let url = GoogleMapsLink.directions(stops: trip.stops) {
                Button {
                    UIApplication.shared.open(url)
                } label: {
                    Label("Open in Google Maps", systemImage: "arrow.up.forward.app")
                }
            }
        } footer: {
            Text("Google Maps shows up to a few stops on the phone; Moto Deck's route uses all of them.")
        }
    }

    // MARK: Offline

    private var offlineSection: some View {
        Section {
            if let saved {
                savedRows(saved)
            }
            if let progress {
                ProgressView(value: progress) { Text("Downloading map…").font(.footnote) }
            } else {
                Button {
                    Task { await saveOffline() }
                } label: {
                    HStack {
                        Label(saved == nil ? "Save for offline riding" : "Save again from here", systemImage: "arrow.down.circle")
                        if working { Spacer(); ProgressView() }
                    }
                }
                .disabled(working || cleanStops.isEmpty)
                if saved != nil {
                    Button("Remove offline route", role: .destructive) { confirmRemove = true }
                        .disabled(working)
                }
            }
            if let offlineMessage {
                Text(offlineMessage).font(.footnote).foregroundStyle(.secondary)
            }
            if hasDash && AppSettings.dashMapTiles {
                MapKeepDaysPicker { Task { await refreshMapReady() } }
            }
        } header: {
            Text("Offline (no signal)")
        } footer: {
            Text(offlineFooter)
        }
    }

    @ViewBuilder
    private func savedRows(_ route: SavedRoute) -> some View {
        if route.stops != cleanStops {
            Label("The stops changed since this was saved. Save it again.", systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.orange)
        } else {
            LabeledContent("Route saved", value: "\(Fmt.km(route.distanceMeters / 1000, digits: 0)) · \(route.steps.count) turns")
            if let date = trip.offlineSavedAt {
                LabeledContent("Saved", value: date.formatted(.relative(presentation: .named)))
            }
            if let mapReady {
                LabeledContent("Dash map on phone", value: "\(Int((mapReady * 100).rounded())) %")
                    .foregroundStyle(mapReady > 0.95 ? Color.primary : Color.orange)
                if let mapExpires, mapReady > 0 {
                    LabeledContent("Map kept until", value: mapExpires.formatted(date: .abbreviated, time: .omitted))
                }
            }
        }
    }

    private var offlineFooter: String {
        var text = "Saves the route and its turns on the phone so turn-by-turn works without signal. Save it with signal, from where the trip starts (for example at home); guidance picks up wherever you join the route. Rerouting needs signal."
        if hasDash && AppSettings.dashMapTiles {
            text += " The dash map along the route is downloaded too, in day and night looks, and kept for \(OfflineTrip.keepDays) days, so save it shortly before the trip."
        }
        return text
    }

    private static func downloadText(_ route: SavedRoute) -> String {
        let tiles: Int = OfflineTrip.tileCount(route)
        let megabytes: Int = max(1, tiles * 15 / 1000)
        let share: Double = Double(tiles) / Double(GoogleAPI.mapTiles.freePerMonth) * 100
        return "Route: \(Fmt.km(route.distanceMeters / 1000, digits: 0)). The dash map needs up to \(tiles.formatted()) map tiles (about \(megabytes) MB). That's up to \(String(format: "%.0f", share)) % of Google's free \(GoogleAPI.mapTiles.freePerMonth.formatted()) tiles a month; tiles already on the phone aren't downloaded again. Use Wi-Fi if you can."
    }

    @MainActor
    private func saveOffline() async {
        working = true
        offlineMessage = nil
        defer { working = false }
        do {
            let origin = try await OfflineTrip.currentLocation()
            let route = try await OfflineTrip.planRoute(from: origin, stops: cleanStops)
            trip.offlineRoute = route.data
            trip.offlineSavedAt = Date()
            if OfflineTrip.themes.isEmpty {
                offlineMessage = "Route saved for offline."
            } else {
                askDownload = route
            }
        } catch {
            offlineMessage = error.localizedDescription
        }
    }

    @MainActor
    private func downloadMap(_ route: SavedRoute) async {
        progress = 0
        let result = await OfflineTrip.downloadMap(route) { done, total in
            Task { @MainActor in progress = total > 0 ? Double(done) / Double(total) : 1 }
        }
        progress = nil
        if result.failed > 0 {
            offlineMessage = "Map: \(result.downloaded) tiles downloaded, \(result.failed) failed. Tap Save again to retry the missing ones."
        } else {
            offlineMessage = "Ready for offline: route and \(result.needed.formatted()) map tiles saved."
        }
        await refreshMapReady()
    }

    private func refreshMapReady() async {
        guard let route = usableSaved else { mapReady = nil; return }
        let ready = await Task.detached(priority: .utility) { OfflineTrip.mapReady(route) }.value
        mapReady = ready?.fraction
        mapExpires = ready?.expires
    }
}

struct TripEditView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var trip: Trip
    let isNew: Bool
    /// A stop as shown (its name) plus what Google gets, so a stop saved as
    /// an exact position keeps it unless the rider retypes it.
    private struct EditStop {
        var text: String
        let query: String
        let name: String
    }
    @State private var stops: [EditStop] = []
    @State private var newStop = ""

    var body: some View {
        Form {
            Section("Trip") {
                TextField("Name", text: $trip.name)
                DatePicker("Date", selection: $trip.plannedDate, displayedComponents: .date)
            }
            Section {
                ForEach(stops.indices, id: \.self) { i in
                    TextField("Stop", text: Binding(
                        get: { i < stops.count ? stops[i].text : "" },
                        set: { if i < stops.count { stops[i].text = $0 } }))
                }
                .onDelete { stops.remove(atOffsets: $0) }
                .onMove { stops.move(fromOffsets: $0, toOffset: $1) }
                HStack {
                    TextField("Add a place or address", text: $newStop)
                        .onSubmit(addStop)
                    Button(action: addStop) { Image(systemName: "plus.circle.fill") }
                        .disabled(newStop.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                HStack {
                    Text("Stops in order")
                    Spacer()
                    EditButton().font(.caption)
                }
            } footer: {
                Text("Use names Google understands (\"Pokhara Lakeside\") or coordinates like 27.7172, 85.3240. The last stop is the destination.")
            }
            Section("Notes") {
                TextField("Fuel stops, permits, weather…", text: $trip.notes, axis: .vertical)
                    .lineLimit(3...8)
            }
        }
        .navigationTitle(isNew ? "New trip" : "Edit trip")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            stops = trip.stops.indices.map { EditStop(text: trip.stopName($0), query: trip.stops[$0], name: trip.stopName($0)) }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    addStop()
                    let kept = stops.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
                    trip.stops = kept.map { stop in
                        let text = stop.text.trimmingCharacters(in: .whitespaces)
                        return text == stop.name ? stop.query : text
                    }
                    trip.stopNames = kept.map { $0.text.trimmingCharacters(in: .whitespaces) }
                    if isNew { context.insert(trip) }
                    dismiss()
                }
            }
        }
    }

    private func addStop() {
        let s = newStop.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return }
        stops.append(EditStop(text: s, query: s, name: s))
        newStop = ""
    }
}

/// "Keep downloaded map": 7, 14 or 30 days (`SettingsKey.mapKeepDays`).
/// Older tiles are deleted the next time the app starts.
struct MapKeepDaysPicker: View {
    var onChange: () -> Void = {}
    @AppStorage(SettingsKey.mapKeepDays) private var days = 14

    var body: some View {
        Picker("Keep downloaded map", selection: $days) {
            Text("7 days").tag(7)
            Text("14 days").tag(14)
            Text("30 days").tag(30)
        }
        .onChange(of: days) { _, _ in onChange() }
    }
}
