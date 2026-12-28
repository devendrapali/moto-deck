import SwiftUI

/// More → Himalayan dash → Ride stats screen: pick the big item and up to
/// six small ones, in order. Saved as settings (in backups).
struct DashStatsSettingsView: View {
    @AppStorage(SettingsKey.dashStatsBig) private var big = DashStat.defaultBig.rawValue
    @AppStorage(SettingsKey.dashStatsSmall) private var smallList = DashStat.defaultSmall.map(\.rawValue).joined(separator: ",")

    private var small: [DashStat] {
        smallList.split(separator: ",").compactMap { DashStat(rawValue: String($0)) }
    }

    var body: some View {
        List {
            Section {
                Picker("Big item", selection: $big) {
                    ForEach(DashStat.allCases) { Text($0.title).tag($0.rawValue) }
                }
            } footer: {
                Text("Shown large at the top. The dash already shows your speed below the picture, so you could use this spot for something else, such as fuel range.")
            }

            Section {
                ForEach(small) { item in
                    Text(item.title)
                }
                .onMove { from, to in
                    var list = small
                    list.move(fromOffsets: from, toOffset: to)
                    save(list)
                }
                .onDelete { offsets in
                    var list = small
                    list.remove(atOffsets: offsets)
                    save(list)
                }
            } header: {
                Text("Small items (\(small.count) of \(DashStat.maxSmall))")
            } footer: {
                Text("The first three go in a row under the big item, the rest to the right of the dash's turn bubble. Drag to reorder (tap Edit), swipe left to remove.")
            }

            Section("Add an item") {
                ForEach(DashStat.allCases.filter { !small.contains($0) }) { item in
                    Button {
                        save(small + [item])
                    } label: {
                        Label(item.title, systemImage: "plus.circle")
                    }
                    .disabled(small.count >= DashStat.maxSmall)
                }
            }

            Section {
                Button("Back to the standard screen") {
                    big = DashStat.defaultBig.rawValue
                    save(DashStat.defaultSmall)
                }
            } footer: {
                Text("Items without a value right now show \"–\": distance, arrival and next stop need navigation; fuel range needs the dash connected; altitude needs a good GPS height.")
            }
        }
        .navigationTitle("Ride stats screen")
        .toolbar { EditButton() }
    }

    private func save(_ list: [DashStat]) {
        smallList = list.prefix(DashStat.maxSmall).map(\.rawValue).joined(separator: ",")
    }
}
