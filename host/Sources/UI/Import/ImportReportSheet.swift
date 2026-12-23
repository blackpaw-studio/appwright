import AgentKit
import EditRunKit
import SwiftUI
import UIKit

/// A finished import whose report has something to say.
struct FinishedImport: Identifiable {
    let project: Project
    let report: ImportReport
    var id: UUID { project.id }
}

/// What an import changed on the way in: counts, renames, skips and warnings. Copy puts the whole report on the
/// pasteboard; Done opens the project.
struct ImportReportSheet: View {
    let finished: FinishedImport
    let onDone: () -> Void

    @State private var didCopy = false

    private var report: ImportReport { finished.report }

    var body: some View {
        NavigationStack {
            List {
                Section("Imported") {
                    LabeledContent("Swift Files", value: "\(report.sourceCount)")
                    LabeledContent("Assets", value: "\(report.assetCount)")
                    LabeledContent("Packages", value: "\(report.packageCount)")
                    ForEach(report.carried, id: \.file) { carried in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: carried.file.rawValue)
                            Text("From \(carried.source)", comment: "The imported file that a project file was made from").font(.footnote).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                if !report.warnings.isEmpty {
                    Section("Warnings") {
                        ForEach(Array(report.warnings.enumerated()), id: \.offset) { _, warning in
                            Label {
                                Text(warning.text) // l10n: ImportReport
                            } icon: {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            }
                        }
                    }
                }
                ForEach(ProjectRootFile.allCases, id: \.self) { file in
                    droppedKeys(of: file)
                }
                if !report.renames.isEmpty {
                    Section("Renamed") {
                        ForEach(report.renames, id: \.from) { rename in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: rename.to)
                                Text(verbatim: rename.from).font(.footnote).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                if !report.skips.isEmpty || !report.skippedKinds.isEmpty {
                    Section {
                        ForEach(report.skippedKinds, id: \.label) { kind in
                            LabeledContent(kind.label, value: "\(kind.count)") // l10n: ImportReport
                        }
                        // By position: files whose names were cut can share a label.
                        ForEach(report.skips.indices, id: \.self) { index in
                            let skip = report.skips[index]
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: skip.path)
                                reason(skip.reason.text)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    } header: {
                        Text("Not Imported")
                    } footer: {
                        Text("Appwright projects hold Swift files and assets, so other files are left out.")
                    }
                }
            }
            .importDemoScroll()
            .navigationTitle(Text(verbatim: finished.project.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(didCopy ? "Copied" : "Copy", systemImage: didCopy ? "checkmark" : "doc.on.doc", action: copy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDone)
                }
            }
        }
        .sensoryFeedback(.success, trigger: didCopy)
    }

    @ViewBuilder private func droppedKeys(of file: ProjectRootFile) -> some View {
        let keys = report.droppedKeys.filter { $0.file == file }
        if !keys.isEmpty {
            Section(String(localized: "Left Out of \(file.rawValue)", comment: "Section header: keys an import did not copy into this file")) {
                // Offsets: two dropped paths can read the same.
                ForEach(Array(keys.enumerated()), id: \.offset) { _, dropped in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: dropped.key)
                        reason(dropped.reason.text)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// A reason, capitalized to stand on its own line.
    private func reason(_ text: String) -> some View {
        Text(text.prefix(1).uppercased() + text.dropFirst()) // l10n: ImportReport
            .font(.footnote).foregroundStyle(.secondary)
    }

    private func copy() {
        UIPasteboard.general.string = report.plainText
        didCopy = true
    }
}

private extension View {
    /// Screenshots (DEBUG, `-import-report-page N`) open the report N screens down.
    @ViewBuilder func importDemoScroll() -> some View {
        #if DEBUG
        let page = UserDefaults.standard.integer(forKey: "import-report-page")
        if page > 0 {
            background(DemoScrollToEnd(pages: page).frame(width: 0, height: 0))
        } else {
            self
        }
        #else
        self
        #endif
    }
}
