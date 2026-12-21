import SwiftUI

/// This month's Google requests from this phone against Google's free
/// monthly allowance, per API.
struct GoogleUsageView: View {
    @State private var month = ApiUsage.thisMonth
    @State private var confirmReset = false
    @State private var refresh = 0

    var body: some View {
        List {
            Section {
                Picker("Month", selection: $month) {
                    Text(ApiUsage.monthTitle(ApiUsage.thisMonth)).tag(ApiUsage.thisMonth)
                    Text(ApiUsage.monthTitle(ApiUsage.lastMonth)).tag(ApiUsage.lastMonth)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Free allowance starts again on \(ApiUsage.nextReset.formatted(date: .abbreviated, time: .shortened)) (the 1st of the month, US Pacific time).")
            }

            Section("Paid per request") {
                ForEach(GoogleAPI.allCases) { api in
                    usageRow(api)
                }
            }

            Section("Always free") {
                LabeledContent("Maps SDK for iOS", value: "No charge")
                Text("The Ride map, the planner and the ride history map. Google doesn't charge for maps in iPhone apps.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                LabeledContent("Opening Google Maps links", value: "No charge")
                Text("Reading a shared maps.app.goo.gl link is a normal web request, not an API call.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Link(destination: URL(string: "https://console.cloud.google.com/google/maps-apis/metrics")!) {
                    Label("Official usage in Google Cloud Console", systemImage: "arrow.up.forward.square")
                }
                Link(destination: URL(string: "https://console.cloud.google.com/billing")!) {
                    Label("Billing and free-trial credit", systemImage: "creditcard")
                }
                Button("Reset these counters", role: .destructive) { confirmReset = true }
            } footer: {
                Text(footerText)
            }
        }
        .id(refresh)
        .navigationTitle("Google usage")
        .refreshable { refresh += 1 }
        .confirmationDialog("Reset the usage counters?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) {
                ApiUsage.reset()
                refresh += 1
            }
        } message: {
            Text("This only clears Moto Deck's own count. Google's real usage isn't affected.")
        }
    }

    private func usageRow(_ api: GoogleAPI) -> some View {
        let used = ApiUsage.count(api, month: month)
        let free = api.freePerMonth
        let fraction = min(1, Double(used) / Double(free))
        let color: Color = fraction >= 0.9 ? .red : (fraction >= 0.6 ? .orange : .green)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(api.title).font(.headline)
                Spacer()
                Text("\(used.formatted()) / \(free.formatted())")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(used > free ? .red : .primary)
            }
            ProgressView(value: fraction)
                .tint(color)
            Text("\(api.usedFor). \(remainingText(used: used, free: free)) Google bills it as \"\(api.sku)\".")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private func remainingText(used: Int, free: Int) -> String {
        if used > free { return "\((used - free).formatted()) over the free allowance – these are charged." }
        return "\((free - used).formatted()) free left."
    }

    private var footerText: String {
        var text = "Counted by Moto Deck on this iPhone"
        if let since = ApiUsage.countingSince {
            text += " since \(since.formatted(date: .abbreviated, time: .omitted))"
        }
        text += ". It can't see other phones or computers using the same key, or anything before counting started – Google Cloud Console shows the official numbers (they can be a day behind). Free amounts are Google's monthly allowance per billing account from its March 2025 price list; a free-trial credit, if you have one, is extra."
        return text
    }
}
