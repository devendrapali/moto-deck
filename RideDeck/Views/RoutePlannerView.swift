import SwiftUI
import SwiftData
import UIKit
import CoreLocation

/// Map-based route planner: tap the map (or a place label) to set the
/// destination, long-press to add a stop on the way, drag pins to adjust,
/// or search. Shows Google's route before starting.
struct RoutePlannerView: View {
    enum Mode {
        case startRide            // Ride tab before a ride
        case duringRide           // sheet from the live ride screen
    }

    let mode: Mode
    var onDone: (() -> Void)?

    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var context
    @Query(sort: \Trip.plannedDate, order: .reverse) private var trips: [Trip]
    @Query(sort: [SortDescriptor(\SavedPlace.sortOrder), SortDescriptor(\SavedPlace.createdAt)])
    private var savedPlaces: [SavedPlace]
    @AppStorage(SettingsKey.dashSSID) private var dashSSID = ""
    @AppStorage(SettingsKey.hasDash) private var hasDash = true
    @AppStorage("plannerMapStyle") private var styleRaw = PlannerMapStyle.standard.rawValue
    @AppStorage("plannerTraffic") private var traffic = false

    @State private var hasKey = MapsSDK.configureIfPossible()
    @State private var stops: [MapStop] = []
    @State private var preview: PlannedRoute?
    @State private var previewError: String?
    @State private var routing = false
    @State private var previewTask: Task<Void, Never>?
    @State private var camera: MapCameraRequest?
    @State private var searchText = ""
    @State private var results: [PlaceResult] = []
    @State private var searching = false
    @State private var searchError: String?
    @State private var useDash = true
    @State private var savingStop: MapStop?
    @State private var saveName = ""
    @State private var showSavedPlaces = false
    @State private var savingTrip = false
    @State private var tripName = ""
    @State private var tripSaved = false
    @FocusState private var searchFocused: Bool

    /// Explicit so it stays internal (@Query adds a private stored property).
    init(mode: Mode, onDone: (() -> Void)? = nil) {
        self.mode = mode
        self.onDone = onDone
    }

    private var style: PlannerMapStyle { PlannerMapStyle(rawValue: styleRaw) ?? .standard }

    var body: some View {
        Group {
            if hasKey {
                planner
            } else {
                noKey
            }
        }
        .onAppear {
            hasKey = MapsSDK.configureIfPossible()
            if Demo.screen == .planner && stops.isEmpty {
                stops = Demo.plannerStops        // screenshots: a ready route, no Google request
                preview = Demo.plannedRoute
                return
            }
            LocationService.shared.requestOneShot()
            takeSharedPlace()
        }
        .onChange(of: model.pendingPlace) { _, _ in takeSharedPlace() }
        .alert("Save as trip", isPresented: $savingTrip) {
            TextField("Trip name", text: $tripName)
            Button("Save") { saveTrip() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Keeps the stops and this route in Trips, with its map. Ride it later, or save it for offline there.")
        }
        .alert("Save place", isPresented: Binding(get: { savingStop != nil }, set: { if !$0 { savingStop = nil } })) {
            TextField("Name, e.g. Home or Office", text: $saveName)
            Button("Save") { saveStop() }
            Button("Cancel", role: .cancel) { savingStop = nil }
        } message: {
            Text("Saved places appear as buttons above the map for one-tap navigation.")
        }
        .sheet(isPresented: $showSavedPlaces) {
            NavigationStack {
                SavedPlacesView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showSavedPlaces = false } }
                    }
            }
        }
    }

    // MARK: Layout

    private var planner: some View {
        ZStack(alignment: .top) {
            GoogleMapView(stops: stops, route: preview?.points ?? [], style: style, traffic: traffic,
                          camera: camera, padding: UIEdgeInsets(top: 64, left: 0, bottom: 8, right: 0),
                          onTap: { c in
                              if searchFocused || !results.isEmpty {
                                  searchFocused = false
                                  results = []
                              } else {
                                  setDestination(c, name: nil)
                              }
                          },
                          onLongPress: { addStop($0) },
                          onPOI: { name, c in setDestination(c, name: name) },
                          onMarkerMoved: { id, c in move(id, to: c) })
            VStack(spacing: 6) {
                searchBar
                if !results.isEmpty { resultsList }
                if results.isEmpty && !searchFocused && !savedPlaces.isEmpty { savedPlacesRow }
                if let searchError {
                    Text(searchError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomCard }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search a place or paste a Google Maps link", text: $searchText)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit { runSearch() }
            if searching {
                ProgressView()
            } else if !searchText.isEmpty {
                Button {
                    searchText = ""
                    results = []
                    searchError = nil
                } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
            }
            Menu {
                Picker("Map", selection: $styleRaw) {
                    ForEach(PlannerMapStyle.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Toggle("Traffic", isOn: $traffic)
                Button {
                    pasteMapsLink()
                } label: {
                    Label("Paste Google Maps link", systemImage: "doc.on.clipboard")
                }
                Button {
                    showSavedPlaces = true
                } label: {
                    Label("Saved places", systemImage: "star")
                }
                if !trips.isEmpty {
                    Menu("Load a planned trip") {
                        ForEach(trips) { trip in
                            Button(trip.name) { load(trip) }
                        }
                    }
                }
            } label: {
                Image(systemName: "square.3.layers.3d").font(.title3)
            }
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    /// One-tap buttons for saved places (scrolls sideways when there are many).
    private var savedPlacesRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(savedPlaces) { place in
                    Button {
                        go(to: place)
                    } label: {
                        Label(place.name, systemImage: place.symbol)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.regularMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var resultsList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(results) { place in
                    Button {
                        searchFocused = false
                        results = []
                        setDestination(place.coordinate, name: place.name)
                        camera = MapCameraRequest(target: .focus(place.coordinate))
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(place.name).font(.subheadline.weight(.semibold))
                            if !place.address.isEmpty {
                                Text(place.address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
        }
        .frame(maxHeight: 260)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var bottomCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if stops.isEmpty {
                Text("Tap the map or a place to set your destination. Long-press to add a stop on the way.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                            stopRow(stop, isDestination: index == stops.count - 1)
                        }
                    }
                }
                .frame(maxHeight: stops.count > 2 ? 110 : nil)
                .fixedSize(horizontal: false, vertical: stops.count <= 2)
            }

            routeSummary

            if preview != nil && !routing {
                Button {
                    tripName = defaultTripName
                    savingTrip = true
                } label: {
                    Label(tripSaved ? "Saved to Trips" : "Save as trip",
                          systemImage: tripSaved ? "checkmark.circle" : "bookmark")
                        .font(.footnote.weight(.semibold))
                }
                .disabled(tripSaved)
            }

            if mode == .startRide && hasDash {
                Toggle(isOn: $useDash) {
                    Label("Show on Himalayan dash", systemImage: "dot.radiowaves.left.and.right")
                        .font(.subheadline)
                }
                if useDash && dashSSID.isEmpty {
                    NavigationLink("Set up the dash first") { DashView() }
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }

            Button(action: start) {
                HStack {
                    Spacer()
                    if model.isStarting { ProgressView().padding(.trailing, 6) }
                    Label(startTitle, systemImage: stops.isEmpty ? "play.fill" : "location.north.line.fill")
                        .font(.headline)
                    Spacer()
                }
                .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isStarting || (mode == .duringRide && stops.isEmpty))

            if mode == .startRide, !stops.isEmpty,
               let url = GoogleMapsLink.directions(stops: stops.map(\.query)) {
                Button {
                    let queries = stops.map(\.query), names = stops.map(\.name)
                    Task { await model.startRide(stops: queries, names: names, navigate: false, connectDash: false) }
                    UIApplication.shared.open(url)
                } label: {
                    Label("Record ride + navigate in Google Maps app", systemImage: "arrow.up.forward.app")
                        .font(.footnote)
                }
            }
            if let error = model.startError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
        .padding()
        .background(.regularMaterial)
    }

    private func stopRow(_ stop: MapStop, isDestination: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isDestination ? "mappin.circle.fill" : "circle.fill")
                .foregroundStyle(isDestination ? .red : .orange)
                .font(isDestination ? .body : .caption)
                .frame(width: 20)
            Text(stop.name)
                .font(.subheadline)
                .lineLimit(1)
            Spacer()
            if stop.coordinate != nil {
                Button {
                    saveName = isSaved(stop) ? "" : (stop.name.hasPrefix("Pin ") || stop.name == "Dropped pin" ? "" : stop.name)
                    savingStop = stop
                } label: {
                    Image(systemName: isSaved(stop) ? "star.fill" : "star")
                        .foregroundStyle(isSaved(stop) ? .yellow : .secondary)
                }
                .buttonStyle(.borderless)
                .disabled(isSaved(stop))
            }
            Button {
                remove(stop.id)
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if let c = stop.coordinate { camera = MapCameraRequest(target: .focus(c)) }
        }
    }

    @ViewBuilder
    private var routeSummary: some View {
        if routing {
            HStack(spacing: 8) {
                ProgressView()
                Text("Finding route…").font(.footnote).foregroundStyle(.secondary)
            }
        } else if let preview {
            HStack(spacing: 14) {
                Label(Fmt.km(preview.distanceMeters / 1000), systemImage: "road.lanes")
                Label(Fmt.duration(preview.durationSeconds), systemImage: "clock")
                if preview.travelMode != "TWO_WHEELER" {
                    Text("car route").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    camera = MapCameraRequest(target: .fitAll)
                } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                .buttonStyle(.borderless)
            }
            .font(.subheadline.weight(.semibold))
        } else if let previewError {
            Text(previewError).font(.footnote).foregroundStyle(.red)
        }
    }

    private var startTitle: String {
        switch mode {
        case .startRide: return stops.isEmpty ? "Start ride (record only)" : "Start navigation"
        case .duringRide: return "Navigate"
        }
    }

    private var noKey: some View {
        VStack(spacing: 16) {
            ContentUnavailableView("Add your Google API key", systemImage: "key",
                                   description: Text("The map, search and routing use your own Google key. Add it in Settings, then come back."))
            NavigationLink("Open Settings") { SettingsView() }
                .buttonStyle(.borderedProminent)
            if mode == .startRide {
                Button("Start ride without navigation") {
                    Task { await model.startRide(stops: [], navigate: false, connectDash: hasDash && useDash) }
                }
            }
        }
        .padding()
    }

    // MARK: Actions

    private func start() {
        let queries = stops.map(\.query)
        let names = stops.map(\.name)
        let planned = preview
        switch mode {
        case .startRide:
            Task {
                await model.startRide(stops: queries, names: names, preplanned: planned,
                                      navigate: !queries.isEmpty, connectDash: hasDash && useDash)
            }
        case .duringRide:
            Task {
                await model.navigate(to: queries, names: names, preplanned: planned)
                onDone?()
            }
        }
    }

    private func setDestination(_ c: CLLocationCoordinate2D, name: String?) {
        let stop = MapStop(name: name ?? "Dropped pin", query: PlacesAPI.query(for: c), coordinate: c)
        if stops.isEmpty {
            stops.append(stop)
        } else {
            stops[stops.count - 1] = stop
        }
        if name == nil { lookUpName(stop.id, c) }
        schedulePreview()
    }

    private func addStop(_ c: CLLocationCoordinate2D) {
        guard !stops.isEmpty else {
            setDestination(c, name: nil)
            return
        }
        let stop = MapStop(name: "Stop", query: PlacesAPI.query(for: c), coordinate: c)
        stops.insert(stop, at: stops.count - 1)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        lookUpName(stop.id, c)
        schedulePreview()
    }

    private func move(_ id: UUID, to c: CLLocationCoordinate2D) {
        guard let i = stops.firstIndex(where: { $0.id == id }) else { return }
        stops[i].coordinate = c
        stops[i].query = PlacesAPI.query(for: c)
        lookUpName(id, c)
        schedulePreview()
    }

    private func remove(_ id: UUID) {
        stops.removeAll { $0.id == id }
        schedulePreview()
    }

    private func load(_ trip: Trip) {
        stops = trip.stops.indices.compactMap { i -> MapStop? in
            let query = trip.stops[i].trimmingCharacters(in: .whitespaces)
            guard !query.isEmpty else { return nil }
            return MapStop(name: trip.stopName(i), query: query, coordinate: GoogleMapsShare.latLng(query))
        }
        schedulePreview()
    }

    private var defaultTripName: String {
        let names = stops.map(\.name).filter { !$0.isEmpty }
        guard let last = names.last else { return "New trip" }
        if names.count == 1 { return "To \(last)" }
        return "\(names[0]) → \(last)"
    }

    /// Saves the stops and the route on screen as a trip – no extra Google request.
    private func saveTrip() {
        guard let preview else { return }
        let name = tripName.trimmingCharacters(in: .whitespaces)
        let trip = Trip(name: name.isEmpty ? defaultTripName : name, stops: stops.map(\.query))
        trip.stopNames = stops.map(\.name)
        var route = preview
        route.names = stops.map(\.name)
        trip.offlineRoute = SavedRoute(route).data
        trip.offlineSavedAt = Date()
        context.insert(trip)
        tripSaved = true
    }

    private func lookUpName(_ id: UUID, _ c: CLLocationCoordinate2D) {
        Task { @MainActor in
            let name = await PlacesAPI.reverseGeocode(c) ?? String(format: "Pin %.5f, %.5f", c.latitude, c.longitude)
            if let i = stops.firstIndex(where: { $0.id == id }), stops[i].coordinate?.latitude == c.latitude {
                stops[i].name = name
            }
        }
    }

    private func runSearch() {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return }
        if GoogleMapsShare.looksLikeMapsLink(query) {
            searchText = ""
            Task { await model.openShared(text: query) }
            return
        }
        searching = true
        searchError = nil
        Task { @MainActor in
            defer { searching = false }
            do {
                let near = LocationService.shared.lastLocation?.coordinate
                results = try await PlacesAPI.search(query, near: near)
                if results.isEmpty { searchError = "Nothing found for \"\(query)\"." }
            } catch {
                results = []
                searchError = error.localizedDescription
            }
        }
    }

    // MARK: Saved and shared places

    private func go(to place: SavedPlace) {
        searchFocused = false
        results = []
        let c = place.coordinate
        setDestination(c, name: place.name)
        camera = MapCameraRequest(target: .focus(c))
    }

    private func isSaved(_ stop: MapStop) -> Bool {
        guard let c = stop.coordinate else { return false }
        return savedPlaces.contains { abs($0.latitude - c.latitude) < 0.00005 && abs($0.longitude - c.longitude) < 0.00005 }
    }

    private func saveStop() {
        guard let stop = savingStop, let c = stop.coordinate else { return }
        let typed = saveName.trimmingCharacters(in: .whitespaces)
        let name = typed.isEmpty ? stop.name : typed
        let next = (savedPlaces.map(\.sortOrder).max() ?? -1) + 1
        context.insert(SavedPlace(name: name, address: stop.name == name ? "" : stop.name,
                                  latitude: c.latitude, longitude: c.longitude, sortOrder: next))
        try? context.save()
        if let i = stops.firstIndex(where: { $0.id == stop.id }) { stops[i].name = name }
        savingStop = nil
    }

    private func pasteMapsLink() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            model.shareError = "The clipboard is empty. In Google Maps tap Share → Copy, then try again."
            return
        }
        Task { await model.openShared(text: text) }
    }

    /// Picks up a place shared from Google Maps as the destination.
    private func takeSharedPlace() {
        guard let place = model.pendingPlace else { return }
        model.pendingPlace = nil
        searchFocused = false
        results = []
        if !place.via.isEmpty {
            // A whole trip from a Google Maps directions link: same stops, same order.
            stops = (place.via + [place]).map { MapStop(name: $0.name, query: $0.query, coordinate: $0.coordinate) }
            schedulePreview()
            camera = MapCameraRequest(target: .fitAll)
        } else if let c = place.coordinate {
            setDestination(c, name: place.name.isEmpty ? nil : place.name)
            camera = MapCameraRequest(target: .focus(c))
        } else {
            // A place name/address: Google Routes finds it; the pin goes where the route ends.
            let stop = MapStop(name: place.name, query: place.query, coordinate: nil)
            if stops.isEmpty { stops.append(stop) } else { stops[stops.count - 1] = stop }
            schedulePreview()
        }
    }

    /// Fetches the route preview shortly after the stops stop changing.
    private func schedulePreview() {
        previewTask?.cancel()
        preview = nil
        previewError = nil
        tripSaved = false
        routing = false
        guard !stops.isEmpty else { return }
        let queries = stops.map(\.query)
        previewTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            guard let origin = await waitForPosition() else {
                guard !Task.isCancelled else { return }
                previewError = "No GPS position yet – go outside or check Location in iPhone Settings, then tap the destination again."
                return
            }
            guard !Task.isCancelled else { return }
            previewError = nil
            routing = true
            do {
                let route = try await RoutesAPI.computeRoute(from: origin, stops: queries)
                guard !Task.isCancelled else { return }
                routing = false
                preview = route
                placeMissingPins(route)
                camera = MapCameraRequest(target: .fitAll)
            } catch {
                guard !Task.isCancelled else { return }
                routing = false
                previewError = error.localizedDescription
            }
        }
    }

    /// The rider's position for the route start. A single location request can
    /// fail or come late (seen 2026-12-23: the map showed the blue dot while the
    /// planner gave up), so keep asking for up to 30 s and plan as soon as a fix arrives.
    @MainActor
    private func waitForPosition() async -> CLLocationCoordinate2D? {
        let location = LocationService.shared
        if let c = location.lastLocation?.coordinate { return c }
        previewError = "Waiting for GPS to plan the route…"
        for tick in 0..<60 {
            if tick % 10 == 0 { location.requestOneShot() }
            try? await Task.sleep(nanoseconds: 500_000_000)
            if Task.isCancelled { return nil }
            if let c = location.lastLocation?.coordinate { return c }
        }
        return nil
    }

    /// Stops typed as addresses (planned trips) get their pin where the
    /// route's leg ends.
    private func placeMissingPins(_ route: PlannedRoute) {
        guard route.points.count > 1 else { return }
        for (i, legEnd) in route.legEndDistances.enumerated() where i < stops.count && stops[i].coordinate == nil {
            let index = route.cumulative.firstIndex { $0 >= legEnd - 1 } ?? route.points.count - 1
            stops[i].coordinate = route.points[min(index, route.points.count - 1)]
        }
    }
}
