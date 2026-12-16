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
    @State private var editing = false

    var body: some View {
        List {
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
            if !trip.notes.isEmpty {
                Section("Notes") { Text(trip.notes) }
            }
            Section {
                Button {
                    Task {
                        await model.startRide(stops: trip.stops, navigate: true, connectDash: true)
                        model.selectedTab = 1
                    }
                } label: {
                    Label("Ride it now (dash + voice)", systemImage: "play.fill")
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
                Text("Google Maps shows up to a few stops on the phone; the dash route uses all of them.")
            }
        }
        .navigationTitle(trip.name)
        .toolbar { Button("Edit") { editing = true } }
        .sheet(isPresented: $editing) {
            NavigationStack { TripEditView(trip: trip, isNew: false) }
        }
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
