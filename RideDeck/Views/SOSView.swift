import SwiftUI
import SwiftData
import MessageUI
import CoreLocation
import UIKit

struct SOSView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var location: LocationService
    @Query(sort: \EmergencyContact.createdAt) private var contacts: [EmergencyContact]
    @State private var composing = false
    @State private var holding = false
    @State private var addingContact = false
    @State private var newName = ""
    @State private var newPhone = ""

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

            Section("Call for help (Nepal)") {
                callRow("Police", number: "100", symbol: "shield.fill")
                callRow("Ambulance", number: "102", symbol: "cross.case.fill")
                callRow("Traffic police", number: "103", symbol: "car.fill")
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
        Link(destination: URL(string: "tel://\(number)")!) {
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
