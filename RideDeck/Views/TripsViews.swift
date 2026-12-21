import SwiftUI
import SwiftData
import UIKit

struct TripsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Trip.plannedDate) private var trips: [Trip]
    @State private var creating = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(trips) { trip in
                    NavigationLink { TripDetailView(trip: trip) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(trip.name).font(.headline)
                            Text("\(trip.plannedDate.formatted(date: .abbreviated, time: .omitted)) · \(trip.stops.count) stops")
                                .font(.caption).foregroundStyle(.secondary)
                            if let last = trip.stops.last {
                                Text("→ \(last)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
                .onDelete { idx in for i in idx { context.delete(trips[i]) } }
            }
            .overlay {
                if trips.isEmpty {
                    ContentUnavailableView("Plan your next ride", systemImage: "map",
                                           description: Text("Add stops, then ride it with turn-by-turn on the dash."))
                }
            }
            .navigationTitle("Trips")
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
    @State private var editing = false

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

    private var routeSection: some View {
        Section("Route") {
            ForEach(Array(trip.stops.enumerated()), id: \.offset) { index, stop in
                HStack {
                    Image(systemName: index == trip.stops.count - 1 ? "mappin.circle.fill" : "\(index + 1).circle")
                        .foregroundStyle(index == trip.stops.count - 1 ? .red : .orange)
                    Text(stop)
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
                    await model.startRide(stops: trip.stops, offline: usableSaved?.planned,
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
    @State private var stops: [String] = []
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
                        get: { i < stops.count ? stops[i] : "" },
                        set: { if i < stops.count { stops[i] = $0 } }))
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
        .onAppear { stops = trip.stops }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    addStop()
                    trip.stops = stops.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    if isNew { context.insert(trip) }
                    dismiss()
                }
            }
        }
    }

    private func addStop() {
        let s = newStop.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return }
        stops.append(s)
        newStop = ""
    }
}
