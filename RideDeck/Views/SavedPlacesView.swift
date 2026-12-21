import SwiftUI
import SwiftData

/// All saved places: tap one to plan a route to it, rename, reorder
/// (Edit) or swipe to delete. New places are saved with the ☆ next to the
/// destination on the Ride map.
struct SavedPlacesView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel
    @Query(sort: [SortDescriptor(\SavedPlace.sortOrder), SortDescriptor(\SavedPlace.createdAt)])
    private var places: [SavedPlace]

    @State private var renaming: SavedPlace?
    @State private var newName = ""

    var body: some View {
        List {
            if places.isEmpty {
                ContentUnavailableView("No saved places yet", systemImage: "star",
                                       description: Text("On the Ride map, set a destination (tap the map, search, or share from Google Maps), then tap ☆ next to it to save it as Home, Office or anything you like."))
            }
            Section {
                ForEach(places) { place in
                    Button {
                        open(place)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: place.symbol)
                                .foregroundStyle(.orange)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(place.name).foregroundStyle(.primary)
                                Text(place.address.isEmpty
                                     ? String(format: "%.5f, %.5f", place.latitude, place.longitude)
                                     : place.address)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "arrow.triangle.turn.up.right.circle")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions(edge: .leading) {
                        Button("Rename") {
                            newName = place.name
                            renaming = place
                        }
                        .tint(.orange)
                    }
                }
                .onDelete(perform: delete)
                .onMove(perform: move)
            } footer: {
                if !places.isEmpty {
                    Text("Tap a place to show the route to it on the Ride map. Swipe right to rename, left to delete; tap Edit to change the order (the first ones show first above the map).")
                }
            }
        }
        .navigationTitle("Saved places")
        .toolbar {
            if !places.isEmpty { EditButton() }
        }
        .alert("Rename place", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if let place = renaming, !name.isEmpty {
                    place.name = name
                    try? context.save()
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    /// Hands the place to the route planner (Ride tab, or the planner sheet).
    private func open(_ place: SavedPlace) {
        model.pendingPlace = SharedPlace(name: place.name, query: PlacesAPI.query(for: place.coordinate),
                                         coordinate: place.coordinate)
        model.selectedTab = 1
        dismiss()
    }

    private func delete(_ offsets: IndexSet) {
        for i in offsets { context.delete(places[i]) }
        try? context.save()
    }

    private func move(_ from: IndexSet, _ to: Int) {
        var ordered = places
        ordered.move(fromOffsets: from, toOffset: to)
        for (i, place) in ordered.enumerated() { place.sortOrder = i }
        try? context.save()
    }
}
