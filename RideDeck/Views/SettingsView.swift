import SwiftUI
import CoreLocation
import UIKit

struct SettingsView: View {
    @AppStorage(SettingsKey.currency) private var currency = "Rs"
    @AppStorage(SettingsKey.travelMode) private var travelMode = "TWO_WHEELER"
    @AppStorage(SettingsKey.voiceGuidance) private var voice = false
    @AppStorage(SettingsKey.autoOdometer) private var autoOdometer = true
    @AppStorage(SettingsKey.walletLock) private var walletLock = false
    @AppStorage(SettingsKey.hasDash) private var hasDash = true
    @EnvironmentObject private var location: LocationService

    @State private var apiKey = AppSettings.googleApiKey
    @State private var keyStatus: String?
    @State private var testing = false
    @State private var apiChecks: [GoogleKeyCheck.Result] = []
    @State private var notificationStatus = ""
    @State private var notificationAlert: String?

    var body: some View {
        Form {
            Section {
                SecureField("Google Maps API key", text: $apiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { AppSettings.googleApiKey = apiKey }
                Button {
                    Task { await testKey() }
                } label: {
                    HStack {
                        Text("Save and test key")
                        if testing { Spacer(); ProgressView() }
                    }
                }
                .disabled(apiKey.isEmpty || testing)
                if let keyStatus {
                    Text(keyStatus).font(.footnote).foregroundStyle(keyStatus.hasPrefix("✓") ? .green : .red)
                }
                keyDiagnostics
                NavigationLink {
                    GoogleUsageView()
                } label: {
                    Label("Google usage this month", systemImage: "chart.bar")
                }
                Picker("Route type", selection: $travelMode) {
                    Text("Two-wheeler").tag("TWO_WHEELER")
                    Text("Car (driving)").tag("DRIVE")
                }
                Toggle("Spoken directions", isOn: $voice)
            } header: {
                Text("Google navigation")
            } footer: {
                Text("In Google Cloud Console: create a project and enable \"Routes API\", \"Maps SDK for iOS\" (the map), \"Map Tiles API\" (the dash map), \"Places API (New)\" (search) and \"Geocoding API\" (names for dropped pins). Create an API key and (recommended) restrict it to iOS apps with the \"App bundle ID\" shown above (Sideloadly may change it from the project's com.yourname.ridedeck). Two-wheeler routing falls back to car routing where Google doesn't offer it. The key is stored in the iPhone Keychain; after changing an existing key, restart the app.")
            }

            Section {
                Toggle("Royal Enfield Tripper dash", isOn: $hasDash)
            } header: {
                Text("Motorcycle")
            } footer: {
                Text("Turn off if your motorcycle has no Tripper dash (or you don't use it). The dash screens and buttons are hidden; navigation, ride log, garage and everything else work the same. Your bike's name, model and tank size are in Garage.")
            }

            Section("Riding") {
                Toggle("Add ride distance to odometer", isOn: $autoOdometer)
                LabeledContent("Location access", value: locationText)
                if location.authorization == .denied {
                    Button("Open iPhone Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            }

            Section("General") {
                TextField("Currency symbol", text: $currency)
                Toggle("Lock wallet with Face ID", isOn: $walletLock)
                LabeledContent("Notifications", value: notificationStatus)
                Button("Allow notifications") {
                    Task { await allowNotifications() }
                }
                if notificationStatus.hasPrefix("Off") {
                    Button("Open iPhone Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
                LabeledContent("App version", value: AppInfo.version)
            }
        }
        .navigationTitle("Settings")
        .onDisappear { AppSettings.googleApiKey = apiKey }
        .task { notificationStatus = await NotificationService.statusText() }
        .alert("Notifications", isPresented: Binding(get: { notificationAlert != nil },
                                                     set: { if !$0 { notificationAlert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(notificationAlert ?? "")
        }
    }

    @ViewBuilder
    private var keyDiagnostics: some View {
        ForEach(apiChecks) { (check: GoogleKeyCheck.Result) in
            Text(Self.checkLine(check))
                .font(.footnote)
                .foregroundStyle(check.ok ? Color.green : Color.red)
        }
        if !apiChecks.isEmpty {
            Text("Maps SDK for iOS (the map on the phone) can't be tested here. If the planner map is grey with no roads, enable it for this key.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        LabeledContent("App bundle ID", value: Bundle.main.bundleIdentifier ?? "unknown")
            .textSelection(.enabled)
            .contextMenu {
                Button("Copy") { UIPasteboard.general.string = Bundle.main.bundleIdentifier }
            }
    }

    private static func checkLine(_ check: GoogleKeyCheck.Result) -> String {
        let mark: String = check.ok ? "✓" : "✗"
        return "\(mark) \(check.api) (\(check.usedFor)): \(check.detail)"
    }

    private var locationText: String {
        switch location.authorization {
        case .authorizedAlways: return "Always"
        case .authorizedWhenInUse: return "While using (OK)"
        case .denied, .restricted: return "Denied"
        default: return "Not asked yet"
        }
    }

    @MainActor
    private func allowNotifications() async {
        let allowed = await NotificationService.requestPermissionResult()
        notificationStatus = await NotificationService.statusText()
        if allowed {
            NotificationService.notifyNow(id: "test-notification", title: "Moto Deck",
                                          body: "Notifications work. You'll get service and document reminders like this.")
            notificationAlert = "Notifications are on. A test notification arrives in a few seconds – lock the phone or go to the Home Screen to see it."
        } else {
            notificationAlert = "Notifications are off for Moto Deck. Tap \"Open iPhone Settings\", then Notifications → Allow Notifications."
        }
    }

    @MainActor
    private func testKey() async {
        AppSettings.googleApiKey = apiKey
        MapsSDK.configureIfPossible()
        testing = true
        apiChecks = []
        defer { testing = false }
        // A tiny Kathmandu → Bhaktapur request to check the key works.
        let origin = CLLocationCoordinate2D(latitude: 27.7172, longitude: 85.3240)
        do {
            let route = try await RoutesAPI.computeRoute(from: origin, stops: ["27.6710, 85.4298"])
            keyStatus = "✓ Key works – test route \(Fmt.km(route.distanceMeters / 1000)) with \(route.steps.count) steps (\(route.travelMode == "TWO_WHEELER" ? "two-wheeler" : "car") routing)."
        } catch {
            keyStatus = error.localizedDescription
        }
        apiChecks = await GoogleKeyCheck.runAll()
    }
}
