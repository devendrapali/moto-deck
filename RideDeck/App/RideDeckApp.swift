import SwiftUI
import SwiftData

@main
struct RideDeckApp: App {
    @StateObject private var model = AppModel()

    init() {
        Demo.prepareDefaults()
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
        // Demo mode (screenshots) keeps its invented data in memory only.
        .modelContainer(for: AppSchema.models, inMemory: Demo.isActive)
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var dash: DashController
    @Query private var bikes: [Bike]
    @Query(sort: [SortDescriptor(\DashImage.sortOrder), SortDescriptor(\DashImage.createdAt)])
    private var dashImages: [DashImage]
    @AppStorage("acceptedTermsVersion") private var acceptedTerms: Int = 0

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
        .task { bootstrap(); backupIfDue() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { backupIfDue() }
        }
        .onOpenURL { model.handleIncoming($0) }
        .overlay(alignment: .top) { shareBanner }
        .background(DashGarageFeed())
        .alert("Google Maps link", isPresented: Binding(get: { model.shareError != nil },
                                                        set: { if !$0 { model.shareError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.shareError ?? "")
        }
        .onChange(of: dashImages.map { "\($0.createdAt.timeIntervalSince1970)|\($0.caption)|\($0.cropZoom ?? 1)|\($0.cropX ?? 0.5)|\($0.cropY ?? 0.5)" }) { _, _ in
            pushImages()
        }
        .sheet(isPresented: Binding(get: { acceptedTerms < AppInfo.termsVersion }, set: { _ in })) {
            DisclaimerSheet { acceptedTerms = AppInfo.termsVersion }
        }
    }

    @ViewBuilder private var shareBanner: some View {
        if model.resolvingShare {
            Label("Opening Google Maps place…", systemImage: "map")
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .padding(.top, 4)
        }
    }

    /// Automatic backup (if due) a few seconds after the app comes to the
    /// front, never during a ride; keeps the backup reminder planned.
    private func backupIfDue() {
        guard !Demo.isActive else { return }
        AutoBackup.scheduleReminder()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !model.isRiding else { return }
            AutoBackup.runIfDue(context: context)
        }
    }

    private func bootstrap() {
        if Demo.isActive {
            if bikes.isEmpty { Demo.seed(context) }
            if let screen = Demo.screen { model.selectedTab = screen.tab }
            Demo.applyLiveState(model)
            return
        }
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
            image.imageData.map { (id: image.createdAt, data: $0, caption: image.caption, crop: image.crop) }
        })
    }
}

struct MoreView: View {
    @AppStorage(SettingsKey.hasDash) private var hasDash = true
    @State private var demoPath = DemoScreen.path(forTab: 4)

    var body: some View {
        NavigationStack(path: $demoPath) {
            List {
                Section {
                    if hasDash {
                        NavigationLink { DashView() } label: {
                            Label("Himalayan dash", systemImage: "dot.radiowaves.left.and.right")
                        }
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
                    NavigationLink { BackupView() } label: {
                        Label("Backup & restore", systemImage: "externaldrive.badge.timemachine")
                    }
                }
                Section {
                    NavigationLink { SettingsView() } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
                Section("About") {
                    NavigationLink { DeveloperView() } label: {
                        Label("Developer", systemImage: "person.crop.circle")
                    }
                    NavigationLink { LegalView() } label: {
                        Label("Disclaimer & privacy", systemImage: "checkmark.shield")
                    }
                    NavigationLink { AboutView() } label: {
                        Label("About & licences", systemImage: "info.circle")
                    }
                }
            }
            .navigationTitle("More")
            .demoDestinations()
        }
    }
}
