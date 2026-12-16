import SwiftUI
import SwiftData
import UIKit

struct RideTabView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var recorder: RideRecorder

    var body: some View {
        NavigationStack {
            Group {
                if recorder.isRecording {
                    LiveRideView()
                } else {
                    StartRideView()
                }
            }
            .navigationTitle(recorder.isRecording ? "Riding" : "Ride")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { RideHistoryView() } label: { Image(systemName: "clock.arrow.circlepath") }
                }
            }
        }
    }
}

// MARK: - Start

struct StartRideView: View {
    @EnvironmentObject private var model: AppModel
    @Query(sort: \Trip.plannedDate, order: .reverse) private var trips: [Trip]
    @State private var stops: [String] = [""]
    @State private var useNav = true
    @State private var useDash = true
    @AppStorage(SettingsKey.dashSSID) private var dashSSID = ""

    private var hasDestination: Bool { stops.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }

    /// Bounds-checked binding so deleting rows can't crash the text fields.
    private func stopBinding(_ i: Int) -> Binding<String> {
        Binding(get: { i < stops.count ? stops[i] : "" },
                set: { if i < stops.count { stops[i] = $0 } })
    }

    var body: some View {
        Form {
            Section {
                ForEach(stops.indices, id: \.self) { i in
                    HStack {
                        Image(systemName: i == stops.count - 1 ? "mappin.circle.fill" : "circle.fill")
                            .foregroundStyle(i == stops.count - 1 ? .red : .orange)
                            .font(i == stops.count - 1 ? .body : .caption)
                        TextField(i == stops.count - 1 ? "Destination (place or address)" : "Stop \(i + 1)", text: stopBinding(i))
                            .textInputAutocapitalization(.words)
                    }
                }
                .onDelete { idx in
                    stops.remove(atOffsets: idx)
                    if stops.isEmpty { stops = [""] }
                }
                Button {
                    stops.insert("", at: max(0, stops.count - 1))
                } label: {
                    Label("Add a stop on the way", systemImage: "plus")
                }
                if !trips.isEmpty {
                    Menu {
                        ForEach(trips) { trip in
                            Button(trip.name) { stops = trip.stops.isEmpty ? [""] : trip.stops }
                        }
                    } label: {
                        Label("Load a planned trip", systemImage: "map")
                    }
                }
            } header: {
                Text("Where to?")
            } footer: {
                Text("Leave empty to just record the ride.")
            }

            Section {
                Toggle(isOn: $useNav) {
                    Label("Google turn-by-turn", systemImage: "arrow.triangle.turn.up.right.diamond")
                }
                .disabled(!hasDestination)
                Toggle(isOn: $useDash) {
                    Label("Show on Himalayan dash", systemImage: "dot.radiowaves.left.and.right")
                }
                if useDash && dashSSID.isEmpty {
                    NavigationLink("Set up the dash first") { DashView() }
                        .foregroundStyle(.orange)
                }
            } footer: {
                Text("Join the dash Wi-Fi (password 12345678) in iPhone Settings before starting. Spoken directions keep working with the screen off.")
            }

            Section {
                Button {
                    Task { await model.startRide(stops: stops, navigate: useNav && hasDestination, connectDash: useDash) }
                } label: {
                    HStack {
                        Spacer()
                        if model.isStarting { ProgressView().padding(.trailing, 6) }
                        Label("Start ride", systemImage: "play.fill").font(.headline)
                        Spacer()
                    }
                }
                .disabled(model.isStarting)

                if hasDestination, let url = GoogleMapsLink.directions(stops: stops) {
                    Button {
                        Task { await model.startRide(stops: stops, navigate: false, connectDash: false) }
                        UIApplication.shared.open(url)
                    } label: {
                        Label("Record ride + navigate in Google Maps app", systemImage: "arrow.up.forward.app")
                    }
                }
            } footer: {
                if let error = model.startError {
                    Text(error).foregroundStyle(.red)
                }
            }
        }
    }
}

// MARK: - Live ride

struct LiveRideView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var recorder: RideRecorder
    @EnvironmentObject private var nav: NavigationEngine
    @EnvironmentObject private var dash: DashController
    @Query private var bikes: [Bike]
    @Query private var maintenance: [MaintenanceItem]

    @State private var rideMode = false
    @State private var confirmStop = false
    @State private var showSOS = false
    @State private var newDestination = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                speedCard
                if let snap = nav.snapshot {
                    navCard(snap)
                } else {
                    addDestination
                }
                if let error = model.startError ?? nav.lastError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                dashCard
                buttons
            }
            .padding()
        }
        .fullScreenCover(isPresented: $rideMode) { RideModeView() }
        .sheet(isPresented: $showSOS) { NavigationStack { SOSView() } }
        .confirmationDialog("End this ride?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("End and save ride", role: .destructive) {
                model.stopRide(context: context, bike: bikes.first, maintenance: maintenance)
            }
        }
    }

    private var speedCard: some View {
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(Int(recorder.currentSpeedKmh.rounded()))")
                    .font(.system(size: 72, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("km/h").foregroundStyle(.secondary)
                Spacer()
            }
            HStack(spacing: 10) {
                StatBox(value: String(format: "%.1f", recorder.distanceMeters / 1000), label: "km")
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    StatBox(value: Fmt.duration(recorder.startDate.map { Date().timeIntervalSince($0) } ?? 0), label: "time")
                }
                StatBox(value: String(format: "%.0f", recorder.averageSpeedKmh), label: "avg km/h")
            }
        }
    }

    private func navCard(_ snap: NavSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: snap.arrived ? Maneuver.arrive.sfSymbol : snap.maneuver.sfSymbol)
                    .font(.system(size: 44, weight: .bold))
                    .frame(width: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text(snap.arrived ? "Arrived" : Fmt.distance(snap.distanceToTurn))
                        .font(.title.bold()).monospacedDigit()
                    Text(snap.offRoute ? "Off route – rerouting…" : snap.instruction)
                        .font(.subheadline)
                        .foregroundStyle(snap.offRoute ? .red : .secondary)
                        .lineLimit(2)
                }
            }
            HStack {
                Label(Fmt.distance(snap.remainingMeters), systemImage: "flag.checkered")
                Spacer()
                Label(Fmt.clock(snap.eta), systemImage: "clock")
                Spacer()
                Button("Stop nav", role: .destructive) { model.stopNavigation() }
                    .font(.caption)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding()
        .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 16))
    }

    private var addDestination: some View {
        HStack {
            TextField("Navigate to…", text: $newDestination)
                .textFieldStyle(.roundedBorder)
            Button {
                Task { await model.navigate(to: [newDestination]) }
            } label: {
                if nav.isRouting { ProgressView() } else { Image(systemName: "arrow.triangle.turn.up.right.diamond.fill") }
            }
            .disabled(newDestination.trimmingCharacters(in: .whitespaces).isEmpty || nav.isRouting)
        }
    }

    private var dashCard: some View {
        HStack {
            Circle().fill(dash.isConnected ? .green : (dash.isActive ? .orange : .gray)).frame(width: 10, height: 10)
            VStack(alignment: .leading) {
                Text("Dash: \(dash.state.rawValue)").font(.subheadline.weight(.semibold))
                Text(dash.isConnected ? dash.videoStatus : (dash.message ?? "Not connected"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            if dash.isActive {
                Picker("Screen", selection: $dash.screen) {
                    ForEach(DashScreen.allCases) { s in Image(systemName: s.symbol).tag(s) }
                }
                .pickerStyle(.menu)
                Button("Disconnect") { dash.disconnect() }.font(.caption)
            } else {
                Button("Connect") { dash.connect(routeTitle: model.activeStops.last ?? "RideDeck") }
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            Button {
                rideMode = true
            } label: {
                Label("Ride Mode (dark screen, saves battery)", systemImage: "moon.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            HStack(spacing: 10) {
                if !model.activeStops.isEmpty, let url = GoogleMapsLink.directions(stops: model.activeStops) {
                    Button { UIApplication.shared.open(url) } label: {
                        Label("Google Maps", systemImage: "arrow.up.forward.app").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                Button { showSOS = true } label: {
                    Label("SOS", systemImage: "sos").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.red)
            }

            Button(role: .destructive) {
                confirmStop = true
            } label: {
                Label("End ride", systemImage: "stop.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        }
    }
}

// MARK: - Ride Mode

/// Pure-black screen at minimum brightness. The proximity sensor turns the
/// display off when the phone is in a pocket or tank bag, while the app
/// stays in the foreground so the dash video keeps streaming.
struct RideModeView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var recorder: RideRecorder
    @EnvironmentObject private var nav: NavigationEngine
    @EnvironmentObject private var dash: DashController
    @State private var savedBrightness: CGFloat = 0.5

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 18) {
                Text("\(Int(recorder.currentSpeedKmh.rounded()))")
                    .font(.system(size: 96, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color(white: 0.35))
                if let snap = nav.snapshot {
                    HStack {
                        Image(systemName: snap.maneuver.sfSymbol)
                        Text(Fmt.distance(snap.distanceToTurn)).monospacedDigit()
                    }
                    .font(.title.bold())
                    .foregroundStyle(Color(white: 0.3))
                }
                Text(dash.isConnected ? "Dash connected" : "Dash: \(dash.state.rawValue)")
                    .font(.footnote)
                    .foregroundStyle(Color(white: 0.25))
                Spacer().frame(height: 60)
                Text("Press and hold to exit")
                    .font(.caption)
                    .foregroundStyle(Color(white: 0.2))
            }
        }
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.8) { dismiss() }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            UIDevice.current.isProximityMonitoringEnabled = true
            savedBrightness = UIScreen.main.brightness
            UIScreen.main.brightness = 0.02
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            UIDevice.current.isProximityMonitoringEnabled = false
            UIScreen.main.brightness = savedBrightness
        }
    }
}

// MARK: - History

struct RideHistoryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Ride.startDate, order: .reverse) private var rides: [Ride]

    var body: some View {
        List {
            if !rides.isEmpty {
                Section {
                    HStack(spacing: 10) {
                        StatBox(value: "\(rides.count)", label: "rides")
                        StatBox(value: Fmt.km(rides.reduce(0) { $0 + $1.distanceKm }, digits: 0), label: "total")
                        StatBox(value: String(format: "%.0f", rides.map(\.maxSpeedKmh).max() ?? 0), label: "top km/h")
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }
            ForEach(rides) { ride in
                NavigationLink { RideDetailView(ride: ride) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ride.title).font(.headline)
                        HStack {
                            Text(ride.startDate.formatted(date: .abbreviated, time: .shortened))
                            Spacer()
                            Text(Fmt.km(ride.distanceKm)).monospacedDigit()
                            Text(Fmt.duration(ride.totalSeconds)).monospacedDigit()
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { idx in
                for i in idx { context.delete(rides[i]) }
            }
        }
        .overlay {
            if rides.isEmpty {
                ContentUnavailableView("No rides yet", systemImage: "road.lanes",
                                       description: Text("Start a ride from the Ride tab."))
            }
        }
        .navigationTitle("Ride history")
    }
}

struct RideDetailView: View {
    @Bindable var ride: Ride
    @State private var gpxURL: URL?

    var body: some View {
        let track = ride.track
        List {
            Section {
                TrackSketch(points: track)
                    .frame(height: 220)
                    .listRowInsets(EdgeInsets())
                    .background(Color.black)
            }
            Section("Stats") {
                LabeledContent("Distance", value: Fmt.km(ride.distanceKm, digits: 2))
                LabeledContent("Total time", value: Fmt.duration(ride.totalSeconds))
                LabeledContent("Moving time", value: Fmt.duration(ride.movingSeconds))
                LabeledContent("Average speed", value: String(format: "%.1f km/h", ride.averageSpeedKmh))
                LabeledContent("Top speed", value: String(format: "%.0f km/h", ride.maxSpeedKmh))
                LabeledContent("Climbing", value: "\(Int(ride.elevationGainMeters)) m")
                LabeledContent("Started", value: ride.startDate.formatted(date: .abbreviated, time: .shortened))
            }
            Section("Details") {
                TextField("Title", text: $ride.title)
                TextField("Notes", text: $ride.notes, axis: .vertical)
                    .lineLimit(3...8)
            }
            Section {
                if let url = GoogleMapsLink.route(points: track) {
                    Link(destination: url) {
                        Label("View route in Google Maps", systemImage: "map")
                    }
                }
                if let gpxURL {
                    ShareLink(item: gpxURL) {
                        Label("Export GPX", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .navigationTitle(ride.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { gpxURL = GPXExporter.file(for: ride) }
    }
}
