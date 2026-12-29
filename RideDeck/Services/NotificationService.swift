import Foundation
import UserNotifications

enum NotificationService {
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// Asks for permission (iOS only shows its prompt the first time) and
    /// returns whether notifications are allowed now.
    static func requestPermissionResult() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let current = await center.notificationSettings().authorizationStatus
        if current == .notDetermined {
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        }
        return current == .authorized || current == .provisional || current == .ephemeral
    }

    static func statusText() async -> String {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: return "Allowed"
        case .denied: return "Off (turn on in iPhone Settings)"
        default: return "Not asked yet"
        }
    }

    static func schedule(id: String, title: String, body: String, at date: Date) {
        cancel(ids: [id])
        guard date > Date() else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
        comps.hour = 9
        comps.minute = 0
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    static func notifyNow(id: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    static func cancel(ids: [String]) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
    }

    /// Takes notifications off the lock screen / Notification Centre, pending ones too.
    static func remove(ids: [String]) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    // MARK: Documents

    static func scheduleDocument(_ doc: DocumentItem) {
        let base = "doc-\(doc.uid.uuidString)"
        cancel(ids: [base + "-before", base + "-day"])
        guard let expiry = doc.expiryDate else { return }
        if doc.remindDaysBefore > 0,
           let before = Calendar.current.date(byAdding: .day, value: -doc.remindDaysBefore, to: expiry) {
            schedule(id: base + "-before", title: "\(doc.displayTitle) expires soon",
                     body: "It expires in \(doc.remindDaysBefore) days, on \(expiry.formatted(date: .abbreviated, time: .omitted)).",
                     at: before)
        }
        schedule(id: base + "-day", title: "\(doc.displayTitle) expires today",
                 body: "Renew it to stay legal on the road.", at: expiry)
    }

    static func cancelDocument(_ doc: DocumentItem) {
        cancel(ids: documentIDs(doc))
    }

    static func documentIDs(_ doc: DocumentItem) -> [String] {
        let base = "doc-\(doc.uid.uuidString)"
        return [base + "-before", base + "-day"]
    }

    // MARK: Maintenance

    static func scheduleMaintenance(_ item: MaintenanceItem) {
        let id = "mnt-\(item.uid.uuidString)"
        cancel(ids: [id])
        guard let due = item.dueDate else { return }
        schedule(id: id, title: "\(item.name) is due", body: "Time-based reminder from your maintenance plan.", at: due)
    }

    static func cancelMaintenance(_ item: MaintenanceItem) {
        cancel(ids: [maintenanceID(item)])
    }

    static func maintenanceID(_ item: MaintenanceItem) -> String { "mnt-\(item.uid.uuidString)" }

    /// Called after a ride is saved: warns about distance-based items that are close.
    static func checkKmReminders(items: [MaintenanceItem], odometer: Double) {
        for item in items {
            guard let remaining = item.remainingKm(odometer: odometer) else { continue }
            if remaining <= 100 && !item.kmReminderSent {
                item.kmReminderSent = true
                let body = remaining <= 0
                    ? "Overdue by \(Int(-remaining)) km."
                    : "Due in \(Int(remaining)) km."
                notifyNow(id: "mntkm-\(item.uid.uuidString)", title: "\(item.name)", body: body)
            }
        }
    }
}
