import SwiftUI
import SwiftData
import UIKit
import CoreLocation

struct RideTabView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var recorder: RideRecorder
    @State private var demoPath = DemoScreen.path(forTab: 1)

    var body: some View {
        NavigationStack(path: $demoPath) {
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
            .demoDestinations()
        }
    }
}

// MARK: - Start

struct StartRideView: View {
    var body: some View {
        RoutePlannerView(mode: .startRide)
            .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Live ride

struct LiveRideView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var recorder: RideRecorder
    @EnvironmentObject private var nav: NavigationEngine
    @EnvironmentObject private var dash: DashController
    @EnvironmentObject private var location: LocationService
    @Query private var bikes: [Bike]
    @Query private var maintenance: [MaintenanceItem]
    @AppStorage("plannerMapStyle") private var styleRaw = PlannerMapStyle.standard.rawValue
    /// Same switch as the planner's layers menu.
    @AppStorage("plannerTraffic") private var traffic = false
    @AppStorage(SettingsKey.hasDash) private var hasDash = true

    @State private var rideMode = false
    @State private var confirmStop = false
    @State private var showSOS = false
    @State private var showPlanner = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if MapsSDK.configured {
                    GoogleMapView(route: nav.route?.points ?? [],
                                  style: PlannerMapStyle(rawValue: styleRaw) ?? .standard,
                                  traffic: traffic,
                                  followLocation: location.lastLocation)
                        .frame(height: 240)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                }
                speedCard
                if let snap = nav.snapshot {
                    navCard(snap)
                } else {
                    addDestination
                }
                if let error = model.startError ?? nav.lastError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                if hasDash { dashCard }
                buttons
            }
            .padding()
        }
        .fullScreenCover(isPresented: $rideMode) { RideModeView() }
        .onChange(of: model.pendingPlace) { _, place in
            if place != nil { showPlanner = true }   // shared from Google Maps mid-ride
        }
        .sheet(isPresented: $showPlanner) {
            NavigationStack {
                RoutePlannerView(mode: .duringRide) { showPlanner = false }
                    .navigationTitle("Navigate to")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showPlanner = false } }
                    }
            }
        }
        .sheet(isPresented: $showSOS) { NavigationStack { SOSView() } }
        // A centred alert (a confirmation dialog popped up at the top of the
        // screen, out of reach – owner, 2026-12-28).
        .alert("End this ride?", isPresented: $confirmStop) {
            Button("Save and end ride") {
                model.stopRide(context: context, bike: bikes.first, maintenance: maintenance)
            }
            Button("End without saving", role: .destructive) {
                model.stopRide(context: context, bike: bikes.first, maintenance: maintenance, save: false)
            }
            Button("Keep riding", role: .cancel) {}
        } message: {
            Text("\"End without saving\" throws this ride away: it won't be in your rides and its km won't be added to the odometer.")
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
        Button {
            showPlanner = true
        } label: {
            HStack {
                if nav.isRouting { ProgressView() } else { Image(systemName: "map") }
                Text("Choose a destination on the map")
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .disabled(nav.isRouting)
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
                Button("Connect") { dash.connect(routeTitle: model.activeStops.last ?? "Moto Deck") }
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
                Label("Dark screen (optional – the dash keeps working when the phone is locked)", systemImage: "moon.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            HStack(spacing: 10) {
                if !model.activeQueries.isEmpty, let url = GoogleMapsLink.directions(stops: model.activeQueries) {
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

/// Pure-black screen at minimum brightness. Optional: with the software
/// video encoder the dash keeps streaming when the phone is simply locked.
/// Only needed if the hardware encoder is selected.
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
    @Query var bikes: [Bike]
    @State private var gpxURL: URL?
    @State private var showFullMap = false
    @State private var track: [TrackPoint] = []
    @State private var profile: ElevationProfile?
    @State private var card: UIImage?
    @AppStorage("plannerMapStyle") private var styleRaw = PlannerMapStyle.standard.rawValue
    @AppStorage(SettingsKey.riderName) private var riderName = ""

    var body: some View {
        List {
            Section {
                trackMap(track)
                    .frame(height: 260)
                    .listRowInsets(EdgeInsets())
            }
            if let profile {
                elevationSection(profile)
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
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    makeCard()
                } label: {
                    Label("Ride card", systemImage: "photo.on.rectangle.angled")
                }
                .disabled(track.count < 2)
            }
        }
        .sheet(isPresented: Binding(get: { card != nil }, set: { if !$0 { card = nil } })) {
            if let card { RideCardSheet(image: card, title: ride.title) }
        }
        .onAppear {
            gpxURL = GPXExporter.file(for: ride)
            let points: [TrackPoint] = ride.track
            track = points
            profile = ElevationProfile.make(points)
            if Demo.screen == .rideCard && card == nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { makeCard() }
            }
        }
    }

    private func elevationSection(_ profile: ElevationProfile) -> some View {
        Section("Elevation") {
            ElevationChart(profile: profile)
                .frame(height: 160)
                .padding(.vertical, 6)
            LabeledContent("Highest point", value: "\(Int(profile.highest.rounded()).formatted()) m")
            LabeledContent("Lowest point", value: "\(Int(profile.lowest.rounded()).formatted()) m")
            LabeledContent("Climb / descent", value: "\(Int(profile.climb.rounded()).formatted()) m / \(Int(profile.descent.rounded()).formatted()) m")
        }
    }

    private func makeCard() {
        card = RideCardView.image(ride: ride, track: track, profile: profile,
                                  header: FileStore.loadImage("header.jpg"),
                                  riderName: riderName.trimmingCharacters(in: .whitespaces),
                                  bikeName: bikes.first?.name ?? "")
    }

    /// The ride on a Google map (free on iPhone); a plain line drawing if no Google key is set.
    @ViewBuilder
    private func trackMap(_ track: [TrackPoint]) -> some View {
        let coords = track.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        if MapsSDK.configureIfPossible() && coords.count > 1 {
            ZStack(alignment: .topTrailing) {
                RideTrackMapView(track: coords, style: PlannerMapStyle(rawValue: styleRaw) ?? .standard)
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
            .fullScreenCover(isPresented: $showFullMap) {
                NavigationStack {
                    RideTrackMapView(track: coords, style: PlannerMapStyle(rawValue: styleRaw) ?? .standard)
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle(ride.title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { showFullMap = false } }
                        }
                }
            }
        } else {
            TrackSketch(points: track)
                .background(Color.black)
        }
    }
}
