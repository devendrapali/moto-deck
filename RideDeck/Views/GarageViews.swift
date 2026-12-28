import SwiftUI
import SwiftData
import UIKit

struct GarageView: View {
    @Query private var bikes: [Bike]
    @Query private var maintenance: [MaintenanceItem]
    @State private var demoPath = DemoScreen.path(forTab: 2)

    private var odo: Double { bikes.first?.odometerKm ?? 0 }
    private var sorted: [MaintenanceItem] {
        maintenance.sorted { $0.progress(odometer: odo) > $1.progress(odometer: odo) }
    }

    var body: some View {
        NavigationStack(path: $demoPath) {
            List {
                if let bike = bikes.first {
                    Section {
                        NavigationLink { BikeEditView(bike: bike) } label: {
                            HStack(spacing: 14) {
                                if let data = bike.photo, let img = UIImage(data: data) {
                                    Image(uiImage: img).resizable().scaledToFill()
                                        .frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 12))
                                } else {
                                    Image(systemName: "motorcycle").font(.title)
                                        .frame(width: 56, height: 56)
                                        .background(Color.orange.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
                                }
                                VStack(alignment: .leading) {
                                    Text(bike.name).font(.headline)
                                    Text("\(bike.modelName) · \(Fmt.km(bike.odometerKm, digits: 0))")
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                Section {
                    ForEach(sorted.prefix(4)) { item in
                        MaintenanceRow(item: item, odometer: odo)
                    }
                    NavigationLink("All maintenance items") { MaintenanceListView() }
                } header: {
                    Text("Coming up")
                }

                Section("Logs") {
                    NavigationLink { ServiceListView() } label: { Label("Service history", systemImage: "wrench.and.screwdriver") }
                    NavigationLink { FuelListView() } label: { Label("Fuel log", systemImage: "fuelpump") }
                    NavigationLink { ExpenseListView() } label: { Label("Other expenses", systemImage: "creditcard") }
                    NavigationLink { SpendingView() } label: { Label("Spending summary", systemImage: "chart.bar") }
                }
            }
            .navigationTitle("Garage")
            .demoDestinations()
        }
    }
}

struct BikeEditView: View {
    @Bindable var bike: Bike
    @State private var scanning = false

    var body: some View {
        Form {
            Section("Bike") {
                TextField("Name", text: $bike.name)
                TextField("Model", text: $bike.modelName)
                DecimalField(title: "Odometer", value: $bike.odometerKm, suffix: "km")
                Button { scanning = true } label: {
                    Label("Scan odometer from the dash", systemImage: "camera.viewfinder")
                }
                DecimalField(title: "Fuel tank", value: $bike.tankLiters, suffix: "L")
            }
            Section {
                PhotoPickerButton(maxDimension: 800, onPick: { bike.photo = $0 }) {
                    Label("Choose photo", systemImage: "photo")
                }
            } footer: {
                Text("Ride distance is added to the odometer automatically (switch this off in Settings).")
            }
        }
        .navigationTitle("Bike")
        .sheet(isPresented: $scanning) { OdometerScanView(bike: bike) }
    }
}

struct MaintenanceRow: View {
    let item: MaintenanceItem
    let odometer: Double

    var body: some View {
        let p = item.progress(odometer: odometer)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.name).font(.subheadline.weight(.semibold))
                Spacer()
                Text(status).font(.caption).foregroundStyle(p >= 1 ? .red : .secondary)
            }
            ProgressView(value: min(p, 1))
                .tint(p >= 1 ? .red : (p > 0.85 ? .orange : .green))
        }
        .padding(.vertical, 2)
    }

    private var status: String {
        var parts: [String] = []
        if let km = item.remainingKm(odometer: odometer) {
            parts.append(km < 0 ? "\(Int(-km)) km over" : "\(Int(km)) km")
        }
        if let date = item.dueDate {
            let days = Calendar.current.dateComponents([.day], from: Date(), to: date).day ?? 0
            parts.append(days < 0 ? "\(-days) d over" : "\(days) d")
        }
        return parts.joined(separator: " · ")
    }
}

struct MaintenanceListView: View {
    @Environment(\.modelContext) private var context
    @Query private var bikes: [Bike]
    @Query(sort: \MaintenanceItem.name) private var items: [MaintenanceItem]
    @State private var editing: MaintenanceItem?
    @State private var creating = false

    private var odo: Double { bikes.first?.odometerKm ?? 0 }

    var body: some View {
        List {
            Section {
                ForEach(items) { item in
                    Button { editing = item } label: { MaintenanceRow(item: item, odometer: odo) }
                        .foregroundStyle(.primary)
                        .swipeActions(edge: .leading) {
                            Button("Done") { markDone(item) }.tint(.green)
                        }
                }
                .onDelete { idx in
                    for i in idx {
                        NotificationService.cancelMaintenance(items[i])
                        context.delete(items[i])
                    }
                }
            } footer: {
                Text("Swipe right on an item to mark it done today at \(Fmt.km(odo, digits: 0)). Default intervals are only a starting point – check your owner's manual.")
            }
        }
        .navigationTitle("Maintenance")
        .toolbar {
            Button { creating = true } label: { Image(systemName: "plus") }
        }
        .sheet(item: $editing) { item in
            NavigationStack { MaintenanceEditView(item: item, isNew: false, odometer: odo) }
        }
        .sheet(isPresented: $creating) {
            NavigationStack {
                MaintenanceEditView(item: MaintenanceItem(name: "", intervalKm: 1000, intervalDays: 0, lastDoneKm: odo),
                                    isNew: true, odometer: odo)
            }
        }
    }

    private func markDone(_ item: MaintenanceItem) {
        item.lastDoneKm = odo
        item.lastDoneDate = Date()
        item.kmReminderSent = false
        NotificationService.scheduleMaintenance(item)
    }
}

struct MaintenanceEditView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var item: MaintenanceItem
    let isNew: Bool
    let odometer: Double
    @State private var intervalKm: Double = 0
    @State private var intervalDays: Double = 0

    var body: some View {
        Form {
            Section("Item") {
                TextField("Name (e.g. Chain lube)", text: $item.name)
                TextField("Notes", text: $item.notes, axis: .vertical)
            }
            Section {
                DecimalField(title: "Every", value: $intervalKm, suffix: "km")
                DecimalField(title: "Or every", value: $intervalDays, suffix: "days")
            } header: {
                Text("Interval")
            } footer: {
                Text("\(Self.monthsHint(intervalDays))Set either to 0 to ignore it. Whichever comes first triggers the reminder.")
            }
            Section("Last done") {
                DecimalField(title: "At odometer", value: $item.lastDoneKm, suffix: "km")
                DatePicker("On", selection: $item.lastDoneDate, displayedComponents: .date)
                Button("Done today at \(Fmt.km(odometer, digits: 0))") {
                    item.lastDoneKm = odometer
                    item.lastDoneDate = Date()
                    item.kmReminderSent = false
                }
            }
        }
        .navigationTitle(isNew ? "New item" : item.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            intervalKm = item.intervalKm
            intervalDays = Double(item.intervalDays)
        }
        .toolbar {
            if isNew {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(isNew ? "Add" : "Done") {
                    item.intervalKm = max(0, intervalKm)
                    item.intervalDays = max(0, Int(intervalDays))
                    item.kmReminderSent = false
                    if isNew { context.insert(item) }
                    NotificationService.scheduleMaintenance(item)
                    dismiss()
                }
                .disabled(item.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }
}

extension MaintenanceEditView {
    /// "182 days ≈ 6 months. " – the time interval is entered in days.
    static func monthsHint(_ days: Double) -> String {
        guard days >= 28 else { return "" }
        let months: Double = days / 30.44
        let rounded: Double = (months * 2).rounded() / 2
        let text: String = rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
        return "\(Int(days)) days ≈ \(text) month\(rounded == 1 ? "" : "s"). "
    }
}

// MARK: - Service history

struct ServiceListView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \ServiceRecord.date, order: .reverse) private var records: [ServiceRecord]
    @Query private var bikes: [Bike]
    @State private var editing: ServiceRecord?
    @State private var creating = false

    var body: some View {
        List {
            if !records.isEmpty {
                Section {
                    LabeledContent("Total spent on service", value: Fmt.money(records.reduce(0) { $0 + $1.cost }))
                }
            }
            ForEach(records) { record in
                Button { editing = record } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(record.title).font(.headline)
                            Spacer()
                            Text(Fmt.money(record.cost)).monospacedDigit()
                        }
                        Text("\(record.date.formatted(date: .abbreviated, time: .omitted)) · \(Fmt.km(record.odometerKm, digits: 0))\(record.workshop.isEmpty ? "" : " · " + record.workshop)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(.primary)
            }
            .onDelete { idx in for i in idx { context.delete(records[i]) } }
        }
        .overlay {
            if records.isEmpty {
                ContentUnavailableView("No services logged", systemImage: "wrench.and.screwdriver")
            }
        }
        .navigationTitle("Service history")
        .toolbar { Button { creating = true } label: { Image(systemName: "plus") } }
        .sheet(item: $editing) { record in
            NavigationStack { ServiceEditView(record: record, isNew: false) }
        }
        .sheet(isPresented: $creating) {
            NavigationStack {
                ServiceEditView(record: ServiceRecord(odometerKm: bikes.first?.odometerKm ?? 0), isNew: true)
            }
        }
    }
}

struct ServiceEditView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var record: ServiceRecord
    let isNew: Bool
    @Query(sort: \MaintenanceItem.name) private var items: [MaintenanceItem]
    @State private var done = Set<UUID>()

    var body: some View {
        Form {
            Section("Service") {
                TextField("Title", text: $record.title)
                DatePicker("Date", selection: $record.date, displayedComponents: .date)
                DecimalField(title: "Odometer", value: $record.odometerKm, suffix: "km")
                DecimalField(title: "Cost", value: $record.cost, suffix: AppSettings.currency)
                TextField("Workshop", text: $record.workshop)
                TextField("Notes (parts, observations…)", text: $record.notes, axis: .vertical)
                    .lineLimit(2...6)
            }
            if isNew && !items.isEmpty {
                Section {
                    ForEach(items) { item in
                        Toggle(item.name, isOn: Binding(
                            get: { done.contains(item.uid) },
                            set: { on in if on { done.insert(item.uid) } else { done.remove(item.uid) } }))
                    }
                } header: {
                    Text("What was done?")
                } footer: {
                    Text("Ticked items are reset in your maintenance plan.")
                }
            }
        }
        .navigationTitle(isNew ? "Log service" : "Service")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isNew {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(isNew ? "Save" : "Done") {
                    if isNew {
                        context.insert(record)
                        for item in items where done.contains(item.uid) {
                            item.lastDoneKm = record.odometerKm
                            item.lastDoneDate = record.date
                            item.kmReminderSent = false
                            NotificationService.scheduleMaintenance(item)
                        }
                    }
                    dismiss()
                }
            }
        }
    }
}
