import SwiftUI
import SwiftData

@main
struct RideDeckApp: App {
    @StateObject private var model = AppModel()

    init() {
        MapsSDK.configureIfPossible()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.recorder)
                .environmentObject(model.nav)
                .environmentObject(model.dash)
                .environmentObject(LocationService.shared)
                .environmentObject(DashLog.shared)
                .preferredColorScheme(.dark)
                .tint(.orange)
        }
        .modelContainer(for: AppSchema.models)
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var dash: DashController
    @Query private var bikes: [Bike]
    @Query(sort: \DashImage.createdAt) private var dashImages: [DashImage]

    var body: some View {
        TabView(selection: $model.selectedTab) {
            DashboardView()
                .tabItem { Label("Home", systemImage: "gauge.with.dots.needle.67percent") }
                .tag(0)
            RideTabView()
                .tabItem { Label("Ride", systemImage: "location.north.line") }
                .tag(1)
            GarageView()
                .tabItem { Label("Garage", systemImage: "wrench.and.screwdriver") }
                .tag(2)
            TripsView()
                .tabItem { Label("Trips", systemImage: "map") }
                .tag(3)
            MoreView()
                .tabItem { Label("More", systemImage: "ellipsis.circle") }
                .tag(4)
        }
        .task { bootstrap() }
        .onOpenURL { model.handleIncoming($0) }
        .overlay(alignment: .top) {
            if model.resolvingShare {
                Label("Opening Google Maps place…", systemImage: "map")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 4)
            }
        }
        .alert("Google Maps link", isPresented: Binding(get: { model.shareError != nil },
                                                        set: { if !$0 { model.shareError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.shareError ?? "")
        }
        .onChange(of: dashImages.map(\.caption)) { _, _ in pushImages() }
    }

    private func bootstrap() {
        let versionKey = "maintenanceSuggestionsVersion"
        if bikes.isEmpty {
            context.insert(Bike())
            for item in MaintenanceItem.defaults(odometer: 0) {
                context.insert(item)
                NotificationService.scheduleMaintenance(item)
            }
            try? context.save()
            UserDefaults.standard.set(MaintenanceItem.suggestionsVersion, forKey: versionKey)
        } else if UserDefaults.standard.integer(forKey: versionKey) < MaintenanceItem.suggestionsVersion {
            // Once per new suggestion list: add the items this install is missing.
            let existing: [MaintenanceItem] = (try? context.fetch(FetchDescriptor<MaintenanceItem>())) ?? []
            let odometer: Double = bikes.first?.odometerKm ?? 0
            for item in MaintenanceItem.upgrade(existing: existing, odometer: odometer) {
                context.insert(item)
            }
            try? context.save()
            let all: [MaintenanceItem] = (try? context.fetch(FetchDescriptor<MaintenanceItem>())) ?? []
            for item in all { NotificationService.scheduleMaintenance(item) }
            UserDefaults.standard.set(MaintenanceItem.suggestionsVersion, forKey: versionKey)
        }
        NotificationService.requestPermission()
        LocationService.shared.requestPermission()
        pushImages()
    }

    private func pushImages() {
        dash.setImages(dashImages.compactMap { image in
            image.imageData.map { ($0, image.caption) }
        })
    }
}

struct MoreView: View {
    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { DashView() } label: {
                        Label("Himalayan dash", systemImage: "dot.radiowaves.left.and.right")
                    }
                    NavigationLink { WalletView() } label: {
                        Label("Document wallet", systemImage: "wallet.pass")
                    }
                    NavigationLink { SOSView() } label: {
                        Label("Emergency SOS", systemImage: "sos")
                    }
                    NavigationLink { RideHistoryView() } label: {
                        Label("Ride history", systemImage: "clock.arrow.circlepath")
                    }
                    NavigationLink { SavedPlacesView() } label: {
                        Label("Saved places", systemImage: "star")
                    }
                }
                Section {
                    NavigationLink { SettingsView() } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                    NavigationLink { AboutView() } label: {
                        Label("About & licences", systemImage: "info.circle")
                    }
                }
            }
            .navigationTitle("More")
        }
    }
}

struct AboutView: View {
    var body: some View {
        List {
            Section {
                Text("Moto Deck is a personal companion app for your Royal Enfield. It is not made by, or affiliated with, Royal Enfield.")
            }
            Section("Dash connection") {
                Text("The Tripper dash connection is a Swift port of better-dash by Norbert Feron and contributors (github.com/OpenMotoDash/better-dash), licensed under the Apache License 2.0. The protocol was reverse-engineered by that project; use it at your own risk and never rely on it for safety.")
                    .font(.footnote)
            }
            Section("Navigation") {
                Text("Maps, routes, place search and the dash map come from Google Maps Platform (Maps SDK for iOS, Routes, Places, Geocoding and Map Tiles APIs) using your own API key. Phone-only navigation opens the Google Maps app.")
                    .font(.footnote)
            }
        }
        .navigationTitle("About")
    }
}
