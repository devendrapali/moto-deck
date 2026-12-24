import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// More → Backup & restore: everything in one file the rider keeps in
/// iCloud Drive, Google Drive or anywhere else, and reads back later.
struct BackupView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var model: AppModel
    @AppStorage(SettingsKey.lastBackup) private var lastBackup: Double = 0
    @AppStorage(SettingsKey.autoBackup) private var autoBackup = AutoBackup.Frequency.weekly.rawValue
    @AppStorage(SettingsKey.backupReminder) private var backupReminder = AutoBackup.Frequency.monthly.rawValue
    @AppStorage(SettingsKey.lastAutoBackup) private var lastAutoBackup: Double = 0
    @State private var autoFiles: [URL] = []

    @State private var exportURL: URL?
    @State private var exporting = false
    @State private var importing = false
    @State private var pending: BackupFile?
    @State private var message: String?
    @State private var failed = false

    var body: some View {
        List {
            backupSection
            automaticSection
            restoreSection
            Section("Not in the backup") {
                Text("Your Google API key (it's a secret – keep it somewhere safe and paste it again after restoring), dash connection logs and downloaded map tiles.")
                    .font(.footnote)
            }
        }
        .navigationTitle("Backup & restore")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                do { pending = try Backup.read(url) } catch { show(error.localizedDescription, failed: true) }
            case .failure(let error):
                show(error.localizedDescription, failed: true)
            }
        }
        .confirmationDialog("Restore this backup?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible) {
            Button("Replace all data with the backup", role: .destructive) { restore() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(pending.map(Self.describe) ?? "")
        }
        .alert(failed ? "Couldn't do that" : "Done", isPresented: Binding(
            get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private var backupSection: some View {
        Section {
            Button {
                makeBackup()
            } label: {
                HStack {
                    Label("Create backup file", systemImage: "square.and.arrow.down.on.square")
                    if exporting { Spacer(); ProgressView() }
                }
            }
            .disabled(exporting)
            if let exportURL {
                ShareLink(item: exportURL) {
                    Label("Save or send the backup…", systemImage: "square.and.arrow.up")
                }
                Text(exportURL.lastPathComponent).font(.caption).foregroundStyle(.secondary)
            }
            LabeledContent("Last backup", value: lastBackupText)
        } header: {
            Text("Back up")
        } footer: {
            Text("One file with your bike, rides and tracks, garage, fuel, spending, trips, documents (with photos), saved places, SOS contacts, dash pictures and settings. Save it somewhere outside the app – iCloud Drive, Google Drive, or send it to yourself – because deleting the app deletes everything in it. Back up before reinstalling or changing the bundle ID in Sideloadly. The file contains your documents, so keep it private.")
        }
    }

    private var automaticSection: some View {
        Section {
            Picker("Automatic backup", selection: $autoBackup) {
                ForEach(AutoBackup.Frequency.allCases) { Text($0.title).tag($0.rawValue) }
            }
            LabeledContent("Last automatic backup", value: lastAutoBackup > 0
                           ? Date(timeIntervalSinceReferenceDate: lastAutoBackup).formatted(.relative(presentation: .named))
                           : "Never")
            Button("Back up to the phone now") {
                do {
                    try AutoBackup.write(context: context)
                    autoFiles = AutoBackup.list()
                } catch {
                    message = error.localizedDescription
                    failed = true
                }
            }
            .disabled(model.isRiding)
            ForEach(autoFiles, id: \.self) { url in
                ShareLink(item: url) {
                    Label(url.deletingPathExtension().lastPathComponent, systemImage: "doc")
                        .font(.footnote)
                }
            }
            Picker("Remind me to save a copy", selection: $backupReminder) {
                ForEach([AutoBackup.Frequency.off, .weekly, .monthly]) { Text($0.title).tag($0.rawValue) }
            }
        } header: {
            Text("Automatic backups")
        } footer: {
            Text("Moto Deck saves a backup on the phone when you open the app and the time has come (never during a ride), and keeps the last \(AutoBackup.keep). Find them in the Files app under On My iPhone → Moto Deck → Backups, or tap one to send it. They are deleted with the app, so the reminder tells you when to save a copy somewhere else with \"Create backup file\" above.")
        }
        .onAppear { autoFiles = AutoBackup.list() }
        .onChange(of: backupReminder) { _, _ in AutoBackup.scheduleReminder() }
    }

    private var restoreSection: some View {
        Section {
            Button {
                importing = true
            } label: {
                Label("Restore from a backup file…", systemImage: "arrow.counterclockwise")
            }
            .disabled(model.isRiding)
        } header: {
            Text("Restore")
        } footer: {
            Text(model.isRiding
                 ? "Finish the ride first."
                 : "Replaces everything in the app with the backup. You'll see what's in the file before anything changes.")
        }
    }

    private var lastBackupText: String {
        guard lastBackup > 0 else { return "Never" }
        return Date(timeIntervalSinceReferenceDate: lastBackup).formatted(.relative(presentation: .named))
    }

    private static func describe(_ file: BackupFile) -> String {
        let date = file.createdAt.formatted(date: .abbreviated, time: .shortened)
        return "Backup from \(date) (app \(file.appVersion)): \(file.summary).\n\nEverything currently in the app is replaced. This can't be undone, so back up first if you want to keep it."
    }

    private func makeBackup() {
        exporting = true
        defer { exporting = false }
        do {
            exportURL = try Backup.export(context: context)
        } catch {
            show("The backup couldn't be created: \(error.localizedDescription)", failed: true)
        }
    }

    private func restore() {
        guard let file = pending else { return }
        pending = nil
        do {
            try Backup.restore(file, context: context)
            show("Restored: \(file.summary). If you use Google maps, paste your API key again in Settings if it's missing.", failed: false)
        } catch {
            show("The restore failed: \(error.localizedDescription)", failed: true)
        }
    }

    private func show(_ text: String, failed: Bool) {
        self.failed = failed
        message = text
    }
}
