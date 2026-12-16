import SwiftUI
import SwiftData
import VisionKit
import UIKit

struct WalletView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \DocumentItem.expiryDate) private var documents: [DocumentItem]
    @AppStorage(SettingsKey.walletLock) private var lockEnabled = false
    @State private var unlocked = false
    @State private var creating = false

    var body: some View {
        Group {
            if lockEnabled && !unlocked {
                VStack(spacing: 16) {
                    Image(systemName: "lock.fill").font(.system(size: 48)).foregroundStyle(.orange)
                    Text("Wallet is locked").font(.headline)
                    Button("Unlock") { Task { await unlock() } }
                        .buttonStyle(.borderedProminent)
                }
                .task { await unlock() }
            } else {
                list
            }
        }
        .navigationTitle("Wallet")
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { unlocked = false }
        }
    }

    private func unlock() async {
        unlocked = await BiometricLock.authenticate(reason: "Unlock your document wallet")
    }

    private var list: some View {
        List {
            ForEach(documents) { doc in
                NavigationLink { DocumentDetailView(doc: doc) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: doc.kindValue.symbol)
                            .font(.title3)
                            .frame(width: 36)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(doc.displayTitle).font(.headline)
                            if !doc.number.isEmpty {
                                Text(doc.number).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        ExpiryBadge(days: doc.daysToExpiry)
                    }
                }
            }
            .onDelete { idx in
                for i in idx {
                    NotificationService.cancelDocument(documents[i])
                    context.delete(documents[i])
                }
            }
        }
        .overlay {
            if documents.isEmpty {
                ContentUnavailableView("No documents yet", systemImage: "wallet.pass",
                                       description: Text("Add your licence, bluebook and insurance. You'll get a reminder before each expires."))
            }
        }
        .toolbar { Button { creating = true } label: { Image(systemName: "plus") } }
        .sheet(isPresented: $creating) {
            NavigationStack { DocumentEditView(doc: DocumentItem(), isNew: true) }
        }
    }
}

struct ExpiryBadge: View {
    let days: Int?

    var body: some View {
        if let days {
            let text = days < 0 ? "Expired" : (days == 0 ? "Today" : "\(days) d")
            let color: Color = days < 0 ? .red : (days <= 30 ? .orange : .green)
            Text(text)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(color.opacity(0.2), in: Capsule())
                .foregroundStyle(color)
        }
    }
}

struct DocumentDetailView: View {
    @Bindable var doc: DocumentItem
    @State private var editing = false
    @State private var zoomed: UIImage?

    var body: some View {
        List {
            Section {
                ForEach([doc.frontImage, doc.backImage].compactMap { $0 }, id: \.self) { data in
                    if let image = UIImage(data: data) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .onTapGesture { zoomed = image }
                    }
                }
            }
            Section {
                LabeledContent("Type", value: doc.kindValue.rawValue)
                if !doc.number.isEmpty { LabeledContent("Number", value: doc.number) }
                if let expiry = doc.expiryDate {
                    LabeledContent("Expires", value: expiry.formatted(date: .long, time: .omitted))
                    LabeledContent("Reminder", value: "\(doc.remindDaysBefore) days before")
                }
                if !doc.notes.isEmpty { Text(doc.notes) }
            }
        }
        .navigationTitle(doc.displayTitle)
        .toolbar { Button("Edit") { editing = true } }
        .sheet(isPresented: $editing) {
            NavigationStack { DocumentEditView(doc: doc, isNew: false) }
        }
        .fullScreenCover(item: Binding(
            get: { zoomed.map { ZoomImage(image: $0) } },
            set: { zoomed = $0?.image })) { item in
            ZoomView(image: item.image)
        }
    }
}

struct ZoomImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

struct ZoomView: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var previousBrightness: CGFloat = 0.5

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .scaleEffect(scale)
                .gesture(MagnifyGesture().onChanged { scale = max(1, $0.magnification) })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.largeTitle).foregroundStyle(.white.opacity(0.8))
            }
            .padding()
        }
        .onAppear {
            // Show documents at full brightness for checkpoints.
            previousBrightness = UIScreen.main.brightness
            UIScreen.main.brightness = 1
        }
        .onDisappear { UIScreen.main.brightness = previousBrightness }
    }
}

struct DocumentEditView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var doc: DocumentItem
    let isNew: Bool
    @State private var hasExpiry = true
    @State private var expiry = Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date()
    @State private var scanning = false

    var body: some View {
        Form {
            Section("Document") {
                Picker("Type", selection: $doc.kind) {
                    ForEach(DocumentKind.allCases) { k in Label(k.rawValue, systemImage: k.symbol).tag(k.rawValue) }
                }
                TextField("Title (optional)", text: $doc.title)
                TextField("Number", text: $doc.number)
                    .textInputAutocapitalization(.characters)
            }
            Section {
                Toggle("Has an expiry date", isOn: $hasExpiry)
                if hasExpiry {
                    DatePicker("Expires", selection: $expiry, displayedComponents: .date)
                    Stepper("Remind \(doc.remindDaysBefore) days before", value: $doc.remindDaysBefore, in: 0...90, step: 5)
                }
            }
            Section {
                imageRow(title: "Front", data: doc.frontImage) { doc.frontImage = $0 }
                imageRow(title: "Back", data: doc.backImage) { doc.backImage = $0 }
                if VNDocumentCameraViewController.isSupported {
                    Button { scanning = true } label: { Label("Scan with camera", systemImage: "doc.viewfinder") }
                }
            } header: {
                Text("Photos")
            } footer: {
                Text("Stored only on this phone.")
            }
            Section {
                TextField("Notes", text: $doc.notes, axis: .vertical)
            }
        }
        .navigationTitle(isNew ? "Add document" : "Edit document")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let date = doc.expiryDate {
                expiry = date
                hasExpiry = true
            } else {
                hasExpiry = isNew
            }
        }
        .sheet(isPresented: $scanning) {
            DocumentScanner { pages in
                if let first = pages.first { doc.frontImage = first.storedJPEG() }
                if pages.count > 1 { doc.backImage = pages[1].storedJPEG() }
            }
            .ignoresSafeArea()
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if isNew { Button("Cancel") { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(isNew ? "Save" : "Done") {
                    doc.expiryDate = hasExpiry ? expiry : nil
                    if isNew { context.insert(doc) }
                    NotificationService.scheduleDocument(doc)
                    dismiss()
                }
            }
        }
    }

    @ViewBuilder
    private func imageRow(title: String, data: Data?, set: @escaping (Data?) -> Void) -> some View {
        HStack {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: 60, height: 40).clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                RoundedRectangle(cornerRadius: 6).fill(Color.gray.opacity(0.25)).frame(width: 60, height: 40)
            }
            PhotoPickerButton(onPick: { set($0) }) {
                Text(data == nil ? "Add \(title.lowercased()) photo" : "Replace \(title.lowercased())")
            }
            .buttonStyle(.borderless)
            Spacer()
            if data != nil {
                Button(role: .destructive) { set(nil) } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
            }
        }
    }
}
