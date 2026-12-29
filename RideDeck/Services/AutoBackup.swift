import Foundation
import SwiftData

/// Automatic backups kept on the phone (Documents/Backups, also visible in
/// the Files app under On My iPhone → Moto Deck), plus a reminder to save a
/// copy somewhere else. A free Apple ID can't use iCloud, and deleting the
/// app deletes these files too – they guard against mistakes inside the
/// app, the reminder guards against losing the phone.
enum AutoBackup {
    enum Frequency: String, CaseIterable, Identifiable {
        case off, daily, weekly, monthly
        var id: String { rawValue }

        var title: String {
            switch self {
            case .off: return "Off"
            case .daily: return "Daily"
            case .weekly: return "Weekly"
            case .monthly: return "Monthly"
            }
        }

        var interval: TimeInterval? {
            switch self {
            case .off: return nil
            case .daily: return 86_400
            case .weekly: return 7 * 86_400
            case .monthly: return 30 * 86_400
            }
        }
    }

    /// How many automatic backups to keep (oldest are deleted).
    static let keep = 5
    private static let prefix = "Moto Deck auto-backup"
    /// Copies made right before a restore, to go back to.
    static let keepSafety = 3
    private static let safetyPrefix = "Moto Deck before restore"
    private static let reminderID = "backup-reminder"

    static var frequency: Frequency {
        Frequency(rawValue: UserDefaults.standard.string(forKey: SettingsKey.autoBackup) ?? "") ?? .weekly
    }

    static var reminder: Frequency {
        Frequency(rawValue: UserDefaults.standard.string(forKey: SettingsKey.backupReminder) ?? "") ?? .monthly
    }

    static var folder: URL { FileStore.url("Backups") }

    static var lastAutoBackup: Date? {
        let t = UserDefaults.standard.double(forKey: SettingsKey.lastAutoBackup)
        return t > 0 ? Date(timeIntervalSinceReferenceDate: t) : nil
    }

    /// Makes a backup if the chosen interval has passed. Called when the app
    /// comes to the front (not during a ride).
    @MainActor
    static func runIfDue(context: ModelContext, log: (String) -> Void = { _ in }) {
        guard let interval = frequency.interval else { return }
        if let last = lastAutoBackup, Date().timeIntervalSince(last) < interval - 3600 { return }
        do {
            let url = try write(context: context)
            log("Automatic backup saved: \(url.lastPathComponent)")
        } catch {
            log("Automatic backup failed: \(error.localizedDescription)")
        }
    }

    /// Writes one backup into the Backups folder and keeps the newest `keep`.
    @MainActor
    @discardableResult
    static func write(context: ModelContext) throws -> URL {
        let url = try save(prefix: prefix, dateFormat: "yyyy-MM-dd HHmm", context: context)
        UserDefaults.standard.set(Date().timeIntervalSinceReferenceDate, forKey: SettingsKey.lastAutoBackup)
        for old in list().dropFirst(keep) { try? FileManager.default.removeItem(at: old) }
        return url
    }

    /// Everything as it is now, saved before a restore and read back once to
    /// be sure it can be used. Separate from the automatic backups, so
    /// neither pushes the other out.
    @MainActor
    static func writeSafetyCopy(context: ModelContext) throws {
        let url = try save(prefix: safetyPrefix, dateFormat: "yyyy-MM-dd HHmmss", context: context)
        _ = try Backup.read(url)
        for old in safetyCopies().dropFirst(keepSafety) { try? FileManager.default.removeItem(at: old) }
    }

    @MainActor
    private static func save(prefix: String, dateFormat: String, context: ModelContext) throws -> URL {
        let data = try Backup.encode(context: context)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = dateFormat
        let url = folder.appendingPathComponent("\(prefix) \(formatter.string(from: Date())).json")
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Automatic backups on the phone, newest first.
    static func list() -> [URL] { files(prefix) }

    /// Copies made before a restore, newest first.
    static func safetyCopies() -> [URL] { files(safetyPrefix) }

    private static func files(_ prefix: String) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Plans the "save a copy off the phone" notification: one interval
    /// after the last backup file you created (or from now if never).
    static func scheduleReminder() {
        NotificationService.cancel(ids: [reminderID])
        guard let interval = reminder.interval else { return }
        let last = UserDefaults.standard.double(forKey: SettingsKey.lastBackup)
        let base = last > 0 ? Date(timeIntervalSinceReferenceDate: last) : Date()
        let due = max(base.addingTimeInterval(interval), Date().addingTimeInterval(86_400))
        NotificationService.schedule(id: reminderID, title: "Back up Moto Deck",
                                     body: "Save a backup somewhere off the phone (Google Drive, Files, or send it to yourself): More → Backup & restore.",
                                     at: due)
    }
}
