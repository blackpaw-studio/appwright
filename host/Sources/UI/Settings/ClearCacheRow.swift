import AgentKit
import EditRunKit
import SwiftUI

/// Settings' row for emptying the caches: their size, a confirmation, and what was freed.
struct ClearCacheRow: View {
    @Bindable var model: CacheClearModel
    @State private var isConfirming = false

    /// The row's icon and title don't dim by themselves when disabled. Full strength while the spinner shows.
    private var looksOff: Bool { model.size != nil && !model.canClear && !model.isClearing }

    var body: some View {
        Button { isConfirming = true } label: {
            SettingsRow(icon: .clearCache, title: "Clear Cache",
                        status: model.isClearing ? RowStatus(text: String(localized: "Clearing…"), isBusy: true) : nil,
                        value: model.size.map(Self.text))
                .opacity(looksOff ? Self.offOpacity : 1)
        }
        .tint(.primary)
        .disabled(!model.canClear)
        .task { await model.refresh() }
        .confirmationDialog("Clear the cache?", isPresented: $isConfirming, titleVisibility: .visible) {
            Button("Clear Cache", role: .destructive) { Task { await model.clear() } }
        } message: {
            Text("Your next build will be slower, and packages will download again. Projects aren't affected.")
        }
        .alert(reportTitle, isPresented: isShowingReport, presenting: model.report) { _ in // l10n: LocalizedStringKey
            Button("OK", role: .cancel) {}
        } message: { report in
            reportMessage(report)
        }
    }

    private var isShowingReport: Binding<Bool> {
        Binding(get: { model.report != nil }, set: { if !$0 { model.report = nil } })
    }

    private var reportTitle: LocalizedStringKey {
        switch model.report {
        case .buildRunning: "A Build Is Running"
        case .cleared(_, isComplete: false): "Cache Partly Cleared"
        default: "Cache Cleared"
        }
    }

    private func reportMessage(_ report: CacheClearModel.Report) -> Text {
        switch report {
        case .buildRunning: Text("Nothing was removed. Try again when the build finishes.")
        case .cleared(let freed, isComplete: true): Text("Freed \(Self.text(freed)).")
        case .cleared(let freed, isComplete: false): Text("Freed \(Self.text(freed)). Some files couldn't be removed.")
        }
    }

    /// The dimming the Apps screen uses for a tile that can't be tapped yet.
    private static let offOpacity = 0.55

    private static func text(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file, spellsOutZero: false)) }
}
