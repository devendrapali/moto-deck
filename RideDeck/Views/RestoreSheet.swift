import SwiftUI
import SwiftData

/// A backup that was opened and waits for the rider's choice.
struct OpenedBackup: Identifiable {
    let id = UUID()
    var file: BackupFile
    /// Made by Moto Deck right before a restore: opened to undo it.
    var isSafetyCopy = false
}

/// Pick which parts of a backup to restore. Nothing changes until "Restore".
struct RestoreSheet: View {
    let file: BackupFile
    /// Called with the chosen parts; the sheet closes itself.
    let restore: (Set<BackupPart>) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<BackupPart>

    private let available: [BackupPart]

    init(file: BackupFile, isSafetyCopy: Bool, restore: @escaping (Set<BackupPart>) -> Void) {
        self.file = file
        self.restore = restore
        let parts = BackupPart.allCases.filter { $0.isIncluded(in: file) }
        available = parts
        // Empty parts would clear what's on the phone: only wanted for an undo.
        _chosen = State(initialValue: Set(parts.filter { isSafetyCopy || $0.contents(of: file) != nil }))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Made", value: file.createdAt.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("App version", value: file.appVersion)
                }
                Section {
                    ForEach(available) { part in
                        Toggle(isOn: binding(part)) {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(part.title)
                                    Text(part.contents(of: file) ?? "Empty in this backup: turning it on clears it").font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: part.symbol)
                            }
                        }
                    }
                    Button(chosen.count == available.count ? "Select none" : "Select all") {
                        chosen = chosen.count == available.count ? [] : Set(available)
                    }
                } header: {
                    Text("Choose what to restore")
                } footer: {
                    Text("Each part you turn on replaces that part on this phone. Everything else stays as it is." + missingText)
                }
                Section {
                    Button("Restore \(chosen.count == available.count ? "everything" : "\(chosen.count) selected")",
                           role: .destructive) {
                        restore(chosen)
                        dismiss()
                    }
                    .disabled(chosen.isEmpty)
                } footer: {
                    Text("Moto Deck first saves a safety copy of what's on the phone now, so you can go back.")
                }
            }
            .navigationTitle("Restore backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private var missingText: String {
        let missing = BackupPart.allCases.filter { !available.contains($0) }.map(\.title)
        return missing.isEmpty ? "" : " Not in this backup: \(missing.joined(separator: ", "))."
    }

    private func binding(_ part: BackupPart) -> Binding<Bool> {
        Binding(get: { chosen.contains(part) },
                set: { if $0 { chosen.insert(part) } else { chosen.remove(part) } })
    }
}
