import AgentKit
import EditRunKit
import SwiftUI

/// What the Show log sheet is presenting. `Identifiable` so a sheet can be driven by it.
struct GuestCrashLogItem: Identifiable, Equatable {
    let id = UUID()
    let report: GuestCrashReport
}

/// The crash record, its frames and the end of the app's output, selectable, with a Copy button.
struct GuestCrashLogSheet: View {
    let report: GuestCrashReport
    @State private var didCopy = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    section("Crash") {
                        (report.summary.reasonLine.isEmpty ? Text("The app stopped without a recorded reason.")
                                                           : Text(verbatim: report.summary.reasonLine))
                            .foregroundStyle(.primary)
                        if report.kind == .signal, let address = report.faultAddress {
                            Text("Fault address \(address)").foregroundStyle(.secondary)
                        }
                    }
                    if !report.frames.isEmpty {
                        section("Frames") {
                            Text(verbatim: report.frames.joined(separator: "\n"))
                        }
                    }
                    section("Output") {
                        (report.logTail.isEmpty ? Text(GuestCrashPresentation.noOutput)  // l10n: GuestCrashPresentation
                                                : Text(verbatim: report.logTail))
                            .foregroundStyle(report.logTail.isEmpty ? .secondary : .primary)
                        if report.logTruncated {
                            Text("Output was cut at 1 MB.").foregroundStyle(.secondary)
                        }
                    }
                }
                .font(.footnote.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .navigationTitle("Crash Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(didCopy ? "Copied" : "Copy", systemImage: didCopy ? "checkmark" : "doc.on.doc", action: copy)
                }
                ToolbarItem(placement: .cancellationAction) { SheetCloseButton() }
            }
        }
    }

    private func section(_ title: LocalizedStringResource, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)  // l10n: LocalizedStringResource
            content()
        }
    }

    private func copy() {
        UIPasteboard.general.string = GuestCrashPresentation.copyText(report)
        didCopy = true
    }
}
