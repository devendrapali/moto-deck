import SwiftUI
import SwiftData
import Charts
import UIKit

/// Fuel efficiency from full-tank to full-tank fills.
struct FuelStats {
    var averageKmPerLiter: Double?
    var costPerKm: Double?
    var totalSpent: Double
    var totalLiters: Double
    var perFill: [PersistentIdentifier: Double] = [:]

    init(entries: [FuelEntry]) {
        let sorted = entries.sorted { $0.odometerKm < $1.odometerKm }
        totalSpent = sorted.reduce(0) { $0 + $1.totalCost }
        totalLiters = sorted.reduce(0) { $0 + $1.liters }
        var lastFullOdo: Double?
        var litersSince: Double = 0
        var costSince: Double = 0
        var km: Double = 0, liters: Double = 0, cost: Double = 0
        for e in sorted {
            if lastFullOdo != nil {
                litersSince += e.liters
                costSince += e.totalCost
            }
            if e.isFullTank {
                if let last = lastFullOdo, e.odometerKm > last, litersSince > 0 {
                    let distance = e.odometerKm - last
                    perFill[e.persistentModelID] = distance / litersSince
                    km += distance
                    liters += litersSince
                    cost += costSince
                }
                lastFullOdo = e.odometerKm
                litersSince = 0
                costSince = 0
            }
        }
        averageKmPerLiter = liters > 0 ? km / liters : nil
        costPerKm = km > 0 ? cost / km : nil
    }
}

struct FuelListView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \FuelEntry.date, order: .reverse) private var entries: [FuelEntry]
    @Query private var bikes: [Bike]
    @State private var editing: FuelEntry?
    @State private var creating = false

    var body: some View {
        let stats = FuelStats(entries: entries)
        List {
            Section {
                HStack(spacing: 10) {
                    StatBox(value: stats.averageKmPerLiter.map { String(format: "%.1f", $0) } ?? "–", label: "km/L avg")
                    StatBox(value: stats.costPerKm.map { Fmt.money($0) } ?? "–", label: "per km")
                    StatBox(value: Fmt.money(stats.totalSpent), label: "total")
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } footer: {
                Text("Efficiency is worked out between full-tank fills.")
            }
            ForEach(entries) { entry in
                Button { editing = entry } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(String(format: "%.2f L", entry.liters)).font(.headline).monospacedDigit()
                            if !entry.isFullTank { Text("partial").font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Text(Fmt.money(entry.totalCost)).monospacedDigit()
                        }
                        HStack {
                            Text("\(entry.date.formatted(date: .abbreviated, time: .omitted)) · \(Fmt.km(entry.odometerKm, digits: 0))")
                            Spacer()
                            if let eff = stats.perFill[entry.persistentModelID] {
                                Text(String(format: "%.1f km/L", eff)).foregroundStyle(.green)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(.primary)
            }
            .onDelete { idx in for i in idx { context.delete(entries[i]) } }
        }
        .navigationTitle("Fuel log")
        .toolbar { Button { creating = true } label: { Image(systemName: "plus") } }
        .sheet(item: $editing) { entry in
            NavigationStack { FuelEditView(entry: entry, isNew: false) }
        }
        .sheet(isPresented: $creating) {
            NavigationStack {
                FuelEditView(entry: FuelEntry(odometerKm: bikes.first?.odometerKm ?? 0,
                                              pricePerLiter: entries.first?.pricePerLiter ?? 0),
                             isNew: true)
            }
        }
    }
}

struct FuelEditView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var bikes: [Bike]
    @Bindable var entry: FuelEntry
    let isNew: Bool

    var body: some View {
        Form {
            Section {
                DatePicker("Date", selection: $entry.date)
                DecimalField(title: "Odometer", value: $entry.odometerKm, suffix: "km")
                DecimalField(title: "Litres", value: $entry.liters, suffix: "L")
                DecimalField(title: "Price per litre", value: $entry.pricePerLiter, suffix: AppSettings.currency)
                LabeledContent("Total", value: Fmt.money(entry.totalCost))
                Toggle("Filled to the top", isOn: $entry.isFullTank)
                TextField("Station", text: $entry.station)
            } footer: {
                Text("Fill to the top each time for accurate km/L.")
            }
        }
        .navigationTitle(isNew ? "Add fuel" : "Fuel")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isNew {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(isNew ? "Save" : "Done") {
                    if isNew {
                        context.insert(entry)
                        if let bike = bikes.first, entry.odometerKm > bike.odometerKm {
                            bike.odometerKm = entry.odometerKm
                        }
                    }
                    dismiss()
                }
                .disabled(entry.liters <= 0)
            }
        }
    }
}

// MARK: - Expenses

struct ExpenseListView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Expense.date, order: .reverse) private var expenses: [Expense]
    @State private var editing: Expense?
    @State private var creating = false

    var body: some View {
        List {
            ForEach(expenses) { expense in
                Button { editing = expense } label: {
                    HStack {
                        Image(systemName: expense.categoryValue.symbol).frame(width: 28).foregroundStyle(.orange)
                        VStack(alignment: .leading) {
                            Text(expense.note.isEmpty ? expense.category : expense.note).font(.subheadline.weight(.semibold))
                            Text("\(expense.category) · \(expense.date.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(Fmt.money(expense.amount)).monospacedDigit()
                    }
                }
                .foregroundStyle(.primary)
            }
            .onDelete { idx in for i in idx { context.delete(expenses[i]) } }
        }
        .overlay {
            if expenses.isEmpty {
                ContentUnavailableView("No expenses yet", systemImage: "creditcard",
                                       description: Text("Parts, gear, insurance, tax, tolls…"))
            }
        }
        .navigationTitle("Expenses")
        .toolbar { Button { creating = true } label: { Image(systemName: "plus") } }
        .sheet(item: $editing) { expense in
            NavigationStack { ExpenseEditView(expense: expense, isNew: false) }
        }
        .sheet(isPresented: $creating) {
            NavigationStack { ExpenseEditView(expense: Expense(), isNew: true) }
        }
    }
}

struct ExpenseEditView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var expense: Expense
    let isNew: Bool

    var body: some View {
        Form {
            Picker("Category", selection: $expense.category) {
                ForEach(ExpenseCategory.allCases) { c in
                    Label(c.rawValue, systemImage: c.symbol).tag(c.rawValue)
                }
            }
            DecimalField(title: "Amount", value: $expense.amount, suffix: AppSettings.currency)
            DatePicker("Date", selection: $expense.date, displayedComponents: .date)
            TextField("What was it?", text: $expense.note)
        }
        .navigationTitle(isNew ? "Add expense" : "Expense")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isNew {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(isNew ? "Save" : "Done") {
                    if isNew { context.insert(expense) }
                    dismiss()
                }
                .disabled(expense.amount <= 0)
            }
        }
    }
}

// MARK: - Spending summary

struct SpendingView: View {
    @Query private var fuel: [FuelEntry]
    @Query private var expenses: [Expense]
    @Query private var services: [ServiceRecord]

    struct Bar: Identifiable {
        var id = UUID()
        var month: Date
        var kind: String
        var amount: Double
    }

    private var bars: [Bar] {
        let cal = Calendar.current
        let thisMonth = cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? Date()
        var result: [Bar] = []
        for offset in (0..<6).reversed() {
            guard let month = cal.date(byAdding: .month, value: -offset, to: thisMonth) else { continue }
            func inMonth(_ d: Date) -> Bool { cal.isDate(d, equalTo: month, toGranularity: .month) }
            result.append(Bar(month: month, kind: "Fuel", amount: fuel.filter { inMonth($0.date) }.reduce(0) { $0 + $1.totalCost }))
            result.append(Bar(month: month, kind: "Service", amount: services.filter { inMonth($0.date) }.reduce(0) { $0 + $1.cost }))
            result.append(Bar(month: month, kind: "Other", amount: expenses.filter { inMonth($0.date) }.reduce(0) { $0 + $1.amount }))
        }
        return result
    }

    var body: some View {
        let data = bars
        let yearStart = Calendar.current.date(byAdding: .year, value: -1, to: Date()) ?? Date()
        List {
            Section("Last 6 months") {
                Chart(data) { bar in
                    BarMark(x: .value("Month", bar.month, unit: .month),
                            y: .value("Amount", bar.amount))
                        .foregroundStyle(by: .value("Type", bar.kind))
                }
                .chartForegroundStyleScale(["Fuel": Color.orange, "Service": Color.blue, "Other": Color.teal])
                .frame(height: 220)
                .padding(.vertical, 8)
            }
            Section("Last 12 months") {
                LabeledContent("Fuel", value: Fmt.money(fuel.filter { $0.date >= yearStart }.reduce(0) { $0 + $1.totalCost }))
                LabeledContent("Service", value: Fmt.money(services.filter { $0.date >= yearStart }.reduce(0) { $0 + $1.cost }))
                ForEach(ExpenseCategory.allCases) { c in
                    let total = expenses.filter { $0.category == c.rawValue && $0.date >= yearStart }.reduce(0) { $0 + $1.amount }
                    if total > 0 { LabeledContent(c.rawValue, value: Fmt.money(total)) }
                }
            }
            Section("All time") {
                let all = fuel.reduce(0) { $0 + $1.totalCost } + services.reduce(0) { $0 + $1.cost } + expenses.reduce(0) { $0 + $1.amount }
                LabeledContent("Total", value: Fmt.money(all))
            }
        }
        .navigationTitle("Spending")
    }
}
