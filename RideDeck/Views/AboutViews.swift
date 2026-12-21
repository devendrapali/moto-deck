import SwiftUI

/// Who made the app and where it lives. Shown in More → Developer.
enum AppInfo {
    static let developerName = "Devendra Pali"
    static let website = URL(string: "https://devendrapali.com.np/")!
    static let github = URL(string: "https://github.com/devendrapali/")!
    static let sourceCode = URL(string: "https://github.com/devendrapali/ride-deck/")!
    static let issues = URL(string: "https://github.com/devendrapali/ride-deck/issues")!
    static let buyMeACoffee = URL(string: "https://buymeacoffee.com/devendrapali")!
    static let googleTerms = URL(string: "https://cloud.google.com/maps-platform/terms")!
    static let googlePrivacy = URL(string: "https://policies.google.com/privacy")!

    /// Bump when the terms change so everyone sees them once more.
    static let termsVersion = 1
    static let termsUpdated = "21 December 2026"

    /// "1.0.24 (24)" – set by the GitHub build from its run number.
    static var version: String {
        let info: [String: Any] = Bundle.main.infoDictionary ?? [:]
        let short: String = (info["CFBundleShortVersionString"] as? String) ?? "?"
        let build: String = (info["CFBundleVersion"] as? String) ?? "?"
        return "\(short) (\(build))"
    }
}

// MARK: - Developer

struct DeveloperView: View {
    var body: some View {
        List {
            header
            Section("Developer") {
                LabeledContent("Name", value: AppInfo.developerName)
                linkRow("Website", detail: "devendrapali.com.np", url: AppInfo.website, icon: "globe")
                linkRow("GitHub", detail: "github.com/devendrapali", url: AppInfo.github, icon: "chevron.left.forwardslash.chevron.right")
            }
            Section {
                linkRow("Buy me a coffee", detail: "buymeacoffee.com/devendrapali", url: AppInfo.buyMeACoffee, icon: "cup.and.saucer")
            } header: {
                Text("Support")
            } footer: {
                Text("Moto Deck is free. If it helps your rides, you can support its development with a coffee. Entirely optional.")
            }
            Section {
                linkRow("Source code", detail: "github.com/devendrapali/ride-deck", url: AppInfo.sourceCode, icon: "shippingbox")
                linkRow("Report a problem or idea", detail: "GitHub issues", url: AppInfo.issues, icon: "exclamationmark.bubble")
                LabeledContent("App version", value: AppInfo.version)
            } header: {
                Text("This app")
            } footer: {
                Text("Moto Deck is a free, independent hobby project made by a rider for riders. It is not an official Royal Enfield or Google product. When reporting a problem, include the app version and, for dash problems, the connection log.")
            }
        }
        .navigationTitle("Developer")
    }

    private var header: some View {
        Section {
            VStack(spacing: 6) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(.orange)
                Text(AppInfo.developerName).font(.title3.weight(.semibold))
                Text("Developer of Moto Deck").font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }

    private func linkRow(_ title: String, detail: String, url: URL, icon: String) -> some View {
        Link(destination: url) {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Disclaimer, terms and privacy

/// One block of the terms: a heading and its paragraphs.
struct LegalSection: Identifiable {
    let title: String
    let paragraphs: [String]
    var id: String { title }

    static let all: [LegalSection] = [
        LegalSection(title: "Not affiliated", paragraphs: [
            "Moto Deck is an independent, unofficial app. It is not made, endorsed, sponsored, approved or supported by Royal Enfield (Eicher Motors Ltd.), Google LLC or Apple Inc.",
            "Royal Enfield, Himalayan and Tripper are trademarks of Eicher Motors Ltd. Google, Google Maps and Google Maps Platform are trademarks of Google LLC. Apple and iPhone are trademarks of Apple Inc. These names are used only to describe what the app works with."
        ]),
        LegalSection(title: "Use at your own risk", paragraphs: [
            "Moto Deck is free and provided \"as is\" and \"as available\", without any warranty of any kind, express or implied, including fitness for a particular purpose, accuracy or reliability.",
            "You use it entirely at your own risk. To the fullest extent allowed by law, the developer is not responsible or liable for any loss, damage, injury, cost or claim arising from using or not being able to use the app. This includes accidents, injury or death, traffic offences or fines, getting lost, damage to your motorcycle, its dash or your phone, voided warranties, lost data and Google charges."
        ]),
        LegalSection(title: "Riding safety", paragraphs: [
            "Never handle the phone while riding. Set your route before you ride, and stop safely if you need to change anything.",
            "Always follow traffic laws, road signs and road conditions over the app. Routes come from Google and may be wrong, out of date, closed or unsuitable for motorcycles. Where Google has no two-wheeler routing (for example in Nepal), car routes are used.",
            "Speed, distance and time are worked out from GPS and may differ from your motorcycle's own readings."
        ]),
        LegalSection(title: "Himalayan dash connection", paragraphs: [
            "The dash connection is unofficial and experimental. It is based on a protocol worked out by the open-source better-dash project, not on information from Royal Enfield.",
            "It may stop working after a motorcycle or dash software update, may show wrong information, and could change settings on the motorcycle. Using it may affect your manufacturer's warranty. If the dash behaves strangely, disconnect and stop using it. Treat everything on the dash as a convenience, never as safety information."
        ]),
        LegalSection(title: "Emergency SOS", paragraphs: [
            "SOS messages and calls depend on mobile signal, battery, location accuracy and your phone's messaging and calling apps. They may fail or be delayed. Moto Deck is not an emergency service and does not replace calling emergency services yourself. The listed emergency numbers are for Nepal."
        ]),
        LegalSection(title: "Maintenance, fuel and documents", paragraphs: [
            "Maintenance intervals and reminders are suggestions only. Follow your owner's manual and your workshop's advice.",
            "Documents stored in the app are personal copies, not official documents. Carry the originals the law requires. Reminders may not fire if notifications are off or the app is removed."
        ]),
        LegalSection(title: "Google Maps Platform and costs", paragraphs: [
            "Maps, search, routes and the dash map use Google Maps Platform with your own API key and Google Cloud account. You are responsible for that account, any charges Google makes, keeping the key safe, and following the Google Maps Platform Terms of Service.",
            "The app's Google usage screen is an estimate counted on this phone only. Google's free monthly amounts and prices are set by Google and can change. Check Google Cloud Console for the real figures."
        ]),
        LegalSection(title: "Privacy", paragraphs: [
            "The developer collects nothing. Moto Deck has no account, no server, no analytics, no ads and no tracking.",
            "Your rides, garage, documents, saved places and settings are stored only on your iPhone, and in your iPhone backups if you use them. Deleting the app deletes them.",
            "Data leaves the phone only when you use a feature that needs it: map, search and route requests (including place names and coordinates) go directly to Google under Google's Privacy Policy; SOS messages go to the contacts you choose; files you export go where you share them. The dash connection uses the motorcycle's own Wi-Fi and stays between the phone and the dash.",
            "Location is used, including in the background, only to record rides, navigate and drive the dash."
        ]),
        LegalSection(title: "Open-source parts", paragraphs: [
            "The dash protocol code is a Swift port of better-dash (github.com/OpenMotoDash/better-dash), licensed under the Apache License 2.0. Map data and imagery © Google and its data providers."
        ]),
        LegalSection(title: "Changes and agreement", paragraphs: [
            "By installing or using Moto Deck you accept these terms. If you do not agree, do not use the app. These terms may change with new versions of the app; the app will show them again when they do."
        ])
    ]
}

struct LegalView: View {
    var body: some View {
        List {
            ForEach(LegalSection.all) { (section: LegalSection) in
                Section(section.title) {
                    ForEach(section.paragraphs, id: \.self) { (text: String) in
                        Text(text).font(.footnote)
                    }
                }
            }
            Section {
                Link("Google Maps Platform Terms of Service", destination: AppInfo.googleTerms)
                Link("Google Privacy Policy", destination: AppInfo.googlePrivacy)
                Link("Questions: contact the developer", destination: AppInfo.website)
            } footer: {
                Text("Last updated \(AppInfo.termsUpdated).")
            }
        }
        .navigationTitle("Disclaimer & privacy")
    }
}

/// Shown once on first launch (and again when `AppInfo.termsVersion` goes up).
struct DisclaimerSheet: View {
    let onAccept: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Moto Deck is a free, unofficial app. Please read this before you ride.")
                        .font(.subheadline.weight(.semibold))
                }
                Section {
                    point("Not affiliated with Royal Enfield, Google or Apple.", icon: "building.2")
                    point("Provided as is, with no warranty. You use it at your own risk; the developer is not liable for accidents, damage, fines or Google charges.", icon: "exclamationmark.shield")
                    point("Never handle the phone while riding. Follow traffic laws and road signs over the app.", icon: "hand.raised")
                    point("The dash connection is unofficial and experimental. It may misbehave or affect your warranty.", icon: "dot.radiowaves.left.and.right")
                    point("SOS can fail without signal. It does not replace calling emergency services.", icon: "sos")
                    point("You use your own Google API key and are responsible for its costs.", icon: "creditcard")
                    point("Your data stays on your iPhone. The developer collects nothing.", icon: "lock")
                }
                Section {
                    NavigationLink("Read the full terms and privacy") { LegalView() }
                }
            }
            .navigationTitle("Before you ride")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                Button(action: onAccept) {
                    Text("I understand and agree").font(.headline).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding()
                .background(.bar)
            }
        }
        .interactiveDismissDisabled()
    }

    private func point(_ text: String, icon: String) -> some View {
        Label {
            Text(text).font(.footnote)
        } icon: {
            Image(systemName: icon).foregroundStyle(.orange)
        }
    }
}

// MARK: - About & licences

struct AboutView: View {
    var body: some View {
        List {
            Section {
                Text("Moto Deck is a companion app for the Royal Enfield Himalayan 450: navigation on the Tripper dash with the phone locked, a ride log, a garage, a document wallet and SOS. It is not made by, or affiliated with, Royal Enfield or Google.")
                LabeledContent("Version", value: AppInfo.version)
                LabeledContent("Developer", value: AppInfo.developerName)
            }
            Section("Dash connection") {
                Text("The Tripper dash connection is a Swift port of better-dash by Norbert Feron and contributors (github.com/OpenMotoDash/better-dash), licensed under the Apache License 2.0. The protocol was reverse-engineered by that project; use it at your own risk and never rely on it for safety.")
                    .font(.footnote)
            }
            Section("Licence") {
                Text("Moto Deck is open source under the MIT License, © 2026 Devendra Pali. It is provided as is, without warranty of any kind.")
                    .font(.footnote)
                Link("Source code on GitHub", destination: AppInfo.sourceCode)
            }
            Section("Navigation") {
                Text("Maps, routes, place search and the dash map come from Google Maps Platform (Maps SDK for iOS, Routes, Places, Geocoding and Map Tiles APIs) using your own API key. Map data © Google. Phone-only navigation opens the Google Maps app.")
                    .font(.footnote)
            }
        }
        .navigationTitle("About")
    }
}
