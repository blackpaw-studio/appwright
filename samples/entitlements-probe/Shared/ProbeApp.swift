import SwiftUI

@main
struct ProbeApp: App {
    @State private var report = ProbeReport.make()

    var body: some Scene {
        WindowGroup { ProbeView(report: report) }
    }
}

struct ProbeView: View {
    let report: ProbeReport

    var body: some View {
        NavigationStack {
            List {
                Section("App Group container") {
                    LabeledContent("Launches counted", value: report.counter.map(String.init) ?? "no container")
                        .font(.headline)
                    ForEach(report.groups) { group in
                        VStack(alignment: .leading, spacing: 4) {
                            Label(group.id, systemImage: group.isAvailable ? "checkmark.circle.fill" : "xmark.circle")
                                .foregroundStyle(group.isAvailable ? .green : .red)
                            Text(group.source).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Section("ALTAppGroups in Info.plist") {
                    Text(report.altAppGroups.isEmpty ? "none" : report.altAppGroups.joined(separator: "\n"))
                        .font(.caption.monospaced())
                }
                Section("Entitlements in embedded.mobileprovision") {
                    Text(report.profileEntitlements).font(.caption2.monospaced())
                }
                Section("Bundle ID") {
                    Text(report.bundleID).font(.caption.monospaced())
                }
            }
            .navigationTitle(report.appName)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
