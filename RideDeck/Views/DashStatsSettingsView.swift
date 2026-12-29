import SwiftUI

/// Himalayan dash → What the dash shows → Ride stats options: pick the big item and up to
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
                NavigationLink {
                    BigStatPicker(big: $big)
                } label: {
                    LabeledContent("Big item", value: DashStat(rawValue: big)?.title ?? DashStat.defaultBig.title)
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
        .navigationTitle("Ride stats options")
        .toolbar { EditButton() }
    }

    private func save(_ list: [DashStat]) {
        smallList = list.prefix(DashStat.maxSmall).map(\.rawValue).joined(separator: ",")
    }
}

/// The big item, as plain rows with a tick (not a pop-up menu: the menu kept
/// jumping back to the top while the dash page refreshed, 2026-12-28).
private struct BigStatPicker: View {
    @Binding var big: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            ForEach(DashStat.allCases) { item in
                Button {
                    big = item.rawValue
                    dismiss()
                } label: {
                    HStack {
                        Text(item.title).foregroundStyle(.primary)
                        Spacer()
                        if big == item.rawValue {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                        }
                    }
                }
            }
        }
        .navigationTitle("Big item")
    }
}
