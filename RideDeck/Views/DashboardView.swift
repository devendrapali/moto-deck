import SwiftUI
import SwiftData
import UIKit

enum DashboardTile: String, CaseIterable, Identifiable {
    case odometer, range, service, fuel, spend, lastRide, rides, documents, dash
    var id: String { rawValue }

    var title: String {
        switch self {
        case .odometer: return "Odometer"
        case .service: return "Next maintenance"
        case .range: return "Fuel range (dash)"
        case .fuel: return "Fuel efficiency"
        case .spend: return "Spent this month"
        case .lastRide: return "Last ride"
        case .rides: return "Total ridden"
        case .documents: return "Documents"
        case .dash: return "Dash status"
        }
    }

    var symbol: String {
        switch self {
        case .odometer: return "gauge.with.dots.needle.33percent"
        case .service: return "wrench.adjustable"
        case .range: return "fuelpump.circle"
        case .fuel: return "fuelpump"
        case .spend: return "indianrupeesign.circle"
        case .lastRide: return "point.bottomleft.forward.to.point.topright.scurvepath"
        case .rides: return "road.lanes"
        case .documents: return "wallet.pass"
        case .dash: return "dot.radiowaves.left.and.right"
        }
    }

    static let defaultList = "odometer,range,service,fuel,spend,lastRide,rides,documents,dash"
}

struct DashboardView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var dash: DashController
    @Query private var bikes: [Bike]
    @Query(sort: \Ride.startDate, order: .reverse) private var rides: [Ride]
    @Query private var maintenance: [MaintenanceItem]
    @Query(sort: \FuelEntry.odometerKm) private var fuel: [FuelEntry]
    @Query private var expenses: [Expense]
    @Query private var services: [ServiceRecord]
    @Query private var documents: [DocumentItem]

    @AppStorage(SettingsKey.dashTiles) private var tileList = DashboardTile.defaultList
    @AppStorage("headerVersion") private var headerVersion = 0
    @AppStorage(SettingsKey.riderName) private var riderName = ""
    @AppStorage(SettingsKey.hasDash) private var hasDash = true
    @State private var header: UIImage?
    @State private var editing = false
    @State private var showSOS = false

    private var bike: Bike? { bikes.first }
    private var tiles: [DashboardTile] {
        tileList.split(separator: ",").compactMap { DashboardTile(rawValue: String($0)) }
            .filter { hasDash || ($0 != .dash && $0 != .range) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    headerCard
                    quickActions
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(tiles) { tile in
                            tileView(tile)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Moto Deck")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Customize") { editing = true }
                }
            }
            .sheet(isPresented: $editing, onDismiss: loadHeader) {
                DashboardEditView()
            }
            .sheet(isPresented: $showSOS) {
                NavigationStack { SOSView() }
            }
            .onAppear(perform: loadHeader)
            .onChange(of: headerVersion) { _, _ in loadHeader() }
        }
    }

    private func loadHeader() {
        header = FileStore.loadImage("header.jpg")
    }

    private var headerCard: some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let header {
                    Image(uiImage: header).resizable().scaledToFill()
                } else {
                    LinearGradient(colors: [.orange.opacity(0.8), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
            .frame(height: 200)
            .frame(maxWidth: .infinity)
            .clipped()

            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(headerTitle).font(.title2.bold())
                    Text(headerSubtitle).font(.subheadline).foregroundStyle(.white.opacity(0.8))
                }
                Spacer()
                if let data = bike?.photo, let photo = UIImage(data: data) {
                    Image(uiImage: photo).resizable().scaledToFill()
                        .frame(width: 64, height: 64)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                }
            }
            .padding()
        }
        .frame(height: 200)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    /// Rider name on top and the bike's name below; without a rider name, bike name and model.
    private var headerTitle: String {
        let rider: String = riderName.trimmingCharacters(in: .whitespaces)
        if !rider.isEmpty { return rider }
        return bike?.name ?? "My bike"
    }

    private var headerSubtitle: String {
        let rider: String = riderName.trimmingCharacters(in: .whitespaces)
        if !rider.isEmpty { return bike?.name ?? "" }
        return bike?.modelName ?? ""
    }

    private var quickActions: some View {
        HStack(spacing: 10) {
            actionButton(model.isRiding ? "Riding" : "Ride", symbol: "play.fill", tint: .orange) {
                model.selectedTab = 1
            }
            if hasDash {
                NavigationLink { DashView() } label: {
                    actionLabel("Dash", symbol: "dot.radiowaves.left.and.right", tint: dash.isConnected ? .green : .blue)
                }
            }
            actionButton("Trips", symbol: "map", tint: .teal) { model.selectedTab = 3 }
            actionButton("SOS", symbol: "sos", tint: .red) { showSOS = true }
        }
    }

    private func actionButton(_ title: String, symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) { actionLabel(title, symbol: symbol, tint: tint) }
    }

    private func actionLabel(_ title: String, symbol: String, tint: Color) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title3)
            Text(title).font(.caption.weight(.semibold))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .foregroundStyle(tint)
        .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: Tiles

    @ViewBuilder
    private func tileView(_ tile: DashboardTile) -> some View {
        let odo = bike?.odometerKm ?? 0
        switch tile {
        case .odometer:
            StatBox(value: Fmt.km(odo, digits: 0), label: tile.title, symbol: tile.symbol)
        case .service:
            if let next = maintenance.max(by: { $0.progress(odometer: odo) < $1.progress(odometer: odo) }) {
                let p = next.progress(odometer: odo)
                StatBox(value: next.name, label: dueText(next, odometer: odo), symbol: tile.symbol,
                        tint: p >= 1 ? .red : (p > 0.85 ? .orange : .primary))
            } else {
                StatBox(value: "–", label: tile.title, symbol: tile.symbol)
            }
        case .range:
            let limit = AppSettings.lowRangeKm
            let low = dash.fuelRange.map { limit > 0 && $0.km <= limit } ?? false
            StatBox(value: dash.fuelRange?.text ?? "–", label: tile.title, symbol: tile.symbol,
                    tint: low ? .orange : .primary)
        case .fuel:
            let eff = FuelStats(entries: fuel).averageKmPerLiter
            StatBox(value: eff.map { String(format: "%.1f km/L", $0) } ?? "–", label: tile.title, symbol: tile.symbol)
        case .spend:
            StatBox(value: Fmt.money(monthSpend), label: tile.title, symbol: tile.symbol)
        case .lastRide:
            if let ride = rides.first {
                StatBox(value: Fmt.km(ride.distanceKm), label: ride.startDate.formatted(.relative(presentation: .named)),
                        symbol: tile.symbol)
            } else {
                StatBox(value: "–", label: "No rides yet", symbol: tile.symbol)
            }
        case .rides:
            StatBox(value: Fmt.km(rides.reduce(0) { $0 + $1.distanceKm }, digits: 0),
                    label: "\(rides.count) rides", symbol: tile.symbol)
        case .documents:
            let expiring = documents.filter { ($0.daysToExpiry ?? 999) <= 30 }
            StatBox(value: expiring.isEmpty ? "All valid" : "\(expiring.count) expiring",
                    label: tile.title, symbol: tile.symbol, tint: expiring.isEmpty ? .primary : .orange)
        case .dash:
            StatBox(value: dash.state.rawValue, label: tile.title, symbol: tile.symbol,
                    tint: dash.isConnected ? .green : .primary)
        }
    }

    private func dueText(_ item: MaintenanceItem, odometer: Double) -> String {
        var parts: [String] = []
        if let km = item.remainingKm(odometer: odometer) {
            parts.append(km < 0 ? "\(Int(-km)) km overdue" : "in \(Int(km)) km")
        }
        if let date = item.dueDate {
            parts.append(date < Date() ? "overdue" : date.formatted(.relative(presentation: .named)))
        }
        return parts.joined(separator: " · ")
    }

    private var monthSpend: Double {
        let cal = Calendar.current
        let now = Date()
        let f = fuel.filter { cal.isDate($0.date, equalTo: now, toGranularity: .month) }.reduce(0) { $0 + $1.totalCost }
        let e = expenses.filter { cal.isDate($0.date, equalTo: now, toGranularity: .month) }.reduce(0) { $0 + $1.amount }
        let s = services.filter { cal.isDate($0.date, equalTo: now, toGranularity: .month) }.reduce(0) { $0 + $1.cost }
        return f + e + s
    }
}

struct DashboardEditView: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var bikes: [Bike]
    @AppStorage(SettingsKey.dashTiles) private var tileList = DashboardTile.defaultList
    @AppStorage("headerVersion") private var headerVersion = 0
    @AppStorage(SettingsKey.riderName) private var riderName = ""
    @State private var order: [DashboardTile] = []
    @State private var enabled = Set<DashboardTile>()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Rider name", text: $riderName)
                        .textContentType(.name)
                        .submitLabel(.done)
                    if let bike = bikes.first {
                        TextField("Bike name", text: Binding(get: { bike.name }, set: { bike.name = $0 }))
                            .submitLabel(.done)
                    }
                } header: {
                    Text("Header text")
                } footer: {
                    Text("Shown on the header picture: rider name on top, bike name below. Leave the rider name empty to show the bike name and model instead. The bike model is set in Garage.")
                }
                Section("Header picture") {
                    PhotoPickerButton(maxDimension: 2000, onPick: { data in
                        FileStore.save(data, as: "header.jpg")
                        headerVersion += 1
                    }) {
                        Label("Choose header picture", systemImage: "photo")
                    }
                    Button(role: .destructive) {
                        FileStore.save(nil, as: "header.jpg")
                        headerVersion += 1
                    } label: {
                        Label("Remove header picture", systemImage: "trash")
                    }
                    if let bike = bikes.first {
                        PhotoPickerButton(maxDimension: 600, onPick: { data in bike.photo = data }) {
                            Label("Choose bike badge photo", systemImage: "person.crop.circle")
                        }
                    }
                }
                Section {
                    ForEach(order) { tile in
                        Toggle(isOn: Binding(
                            get: { enabled.contains(tile) },
                            set: { on in if on { enabled.insert(tile) } else { enabled.remove(tile) } }
                        )) {
                            Label(tile.title, systemImage: tile.symbol)
                        }
                    }
                    .onMove { from, to in order.move(fromOffsets: from, toOffset: to) }
                } header: {
                    Text("Tiles")
                } footer: {
                    Text("Drag to reorder, switch off what you don't need.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Customize")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        tileList = order.filter { enabled.contains($0) }.map(\.rawValue).joined(separator: ",")
                        dismiss()
                    }
                }
            }
            .onAppear {
                let current = tileList.split(separator: ",").compactMap { DashboardTile(rawValue: String($0)) }
                enabled = Set(current)
                order = current + DashboardTile.allCases.filter { !current.contains($0) }
            }
        }
    }
}
