import SwiftUI
import SwiftData
import MessageUI
import CoreLocation
import UIKit

/// A public emergency number shown in SOS. Editable, so riders anywhere can
/// use their own country's numbers; the defaults are Nepal's.
struct EmergencyNumber: Codable, Hashable, Identifiable {
    var title: String
    var number: String
    var id: String { title + "|" + number }

    static let nepalDefaults: [EmergencyNumber] = [
        EmergencyNumber(title: "Police", number: "100"),
        EmergencyNumber(title: "Ambulance", number: "102"),
        EmergencyNumber(title: "Traffic police", number: "103"),
    ]

    static var saved: [EmergencyNumber] {
        get {
            guard let data = UserDefaults.standard.data(forKey: SettingsKey.emergencyNumbers),
                  let list = try? JSONDecoder().decode([EmergencyNumber].self, from: data) else { return nepalDefaults }
            return list
        }
        set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: SettingsKey.emergencyNumbers)
        }
    }

    var symbol: String {
        let t = title.lowercased()
        if t.contains("ambul") || t.contains("medic") || t.contains("hospital") { return "cross.case.fill" }
        if t.contains("traffic") { return "car.fill" }
        if t.contains("fire") { return "flame.fill" }
        if t.contains("police") { return "shield.fill" }
        return "phone.fill"
    }
}

struct SOSView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var location: LocationService
    @Query(sort: \EmergencyContact.createdAt) private var contacts: [EmergencyContact]
    @State private var composing = false
    @State private var holding = false
    @State private var addingContact = false
    @State private var newName = ""
    @State private var newPhone = ""
    @State private var numbers: [EmergencyNumber] = EmergencyNumber.saved
    @State private var addingNumber = false
    @State private var numberTitle = ""
    @State private var numberValue = ""

    private var message: String {
        var text = "SOS – I need help."
        if let loc = location.lastLocation {
            text += String(format: " My location: https://maps.google.com/?q=%.6f,%.6f", loc.coordinate.latitude, loc.coordinate.longitude)
            text += " (±\(Int(loc.horizontalAccuracy)) m, \(loc.timestamp.formatted(date: .omitted, time: .shortened)))"
        } else {
            text += " (Location unavailable.)"
        }
        return text
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Color.red.opacity(holding ? 1 : 0.85))
                            .frame(width: 150, height: 150)
                            .scaleEffect(holding ? 1.08 : 1)
                        Text("SOS").font(.system(size: 44, weight: .heavy)).foregroundStyle(.white)
                    }
                    .onLongPressGesture(minimumDuration: 1.2, pressing: { pressing in
                        withAnimation(.easeInOut(duration: 0.2)) { holding = pressing }
                    }, perform: sendSOS)
                    Text(contacts.isEmpty ? "Add an emergency contact below first." : "Hold for 1 second to text your location to \(contacts.count) contact\(contacts.count == 1 ? "" : "s").")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .onAppear { location.requestOneShot() }

            Section {
                ForEach(numbers) { (item: EmergencyNumber) in
                    callRow(item.title, number: item.number, symbol: item.symbol)
                }
                .onDelete { idx in
                    numbers.remove(atOffsets: idx)
                    EmergencyNumber.saved = numbers
                }
                Button { addingNumber = true } label: { Label("Add emergency number", systemImage: "plus") }
                if numbers != EmergencyNumber.nepalDefaults {
                    Button("Use Nepal numbers (100, 102, 103)") {
                        numbers = EmergencyNumber.nepalDefaults
                        EmergencyNumber.saved = numbers
                    }
                }
            } header: {
                Text("Call for help")
            } footer: {
                Text("Nepal's numbers are set by default. Swipe left to delete, and add your own country's numbers.")
            }

            Section {
                ForEach(contacts) { contact in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(contact.name).font(.headline)
                            Text(contact.phone).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let url = URL(string: "tel://\(contact.phone.filter { $0.isNumber || $0 == "+" })") {
                            Link(destination: url) { Image(systemName: "phone.fill") }
                        }
                    }
                }
                .onDelete { idx in for i in idx { context.delete(contacts[i]) } }
                Button { addingContact = true } label: { Label("Add contact", systemImage: "person.badge.plus") }
            } header: {
                Text("Emergency contacts")
            }
        }
        .navigationTitle("SOS")
        .sheet(isPresented: $composing) {
            MessageComposer(recipients: contacts.map(\.phone), body: message)
                .ignoresSafeArea()
        }
        .alert("Emergency number", isPresented: $addingNumber) {
            TextField("Name (e.g. Police)", text: $numberTitle)
            TextField("Number", text: $numberValue).keyboardType(.phonePad)
            Button("Add") {
                let number = numberValue.filter { $0.isNumber || $0 == "+" }
                if !number.isEmpty {
                    let title = numberTitle.trimmingCharacters(in: .whitespaces)
                    numbers.append(EmergencyNumber(title: title.isEmpty ? number : title, number: number))
                    EmergencyNumber.saved = numbers
                }
                numberTitle = ""
                numberValue = ""
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Emergency contact", isPresented: $addingContact) {
            TextField("Name", text: $newName)
            TextField("Phone", text: $newPhone).keyboardType(.phonePad)
            Button("Add") {
                let phone = newPhone.trimmingCharacters(in: .whitespaces)
                if !phone.isEmpty {
                    context.insert(EmergencyContact(name: newName.isEmpty ? phone : newName, phone: phone))
                }
                newName = ""
                newPhone = ""
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func callRow(_ title: String, number: String, symbol: String) -> some View {
        Link(destination: URL(string: "tel://\(number)") ?? URL(string: "tel://")!) {
            HStack {
                Label(title, systemImage: symbol)
                Spacer()
                Text(number).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }

    private func sendSOS() {
        guard !contacts.isEmpty else {
            addingContact = true
            return
        }
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        if MFMessageComposeViewController.canSendText() {
            composing = true
        } else {
            let numbers = contacts.map(\.phone).joined(separator: ",")
            let body = message.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            if let url = URL(string: "sms:\(numbers)&body=\(body)") {
                UIApplication.shared.open(url)
            }
        }
    }
}
