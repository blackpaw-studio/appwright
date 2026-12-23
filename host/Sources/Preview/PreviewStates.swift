import AgentKit
import EditRunKit
import SwiftUI

/// What fills the pane while no preview runs.
struct PreviewMessage: View {
    let display: PreviewPaneDisplay
    /// The open file, for the hint on how to add a preview; nil when it can't have one.
    let fileName: String?
    /// The crash the preview's own files recorded, if any.
    let crashReason: String?
    let onResume: () -> Void
    let onRetry: () -> Void
    let onSelectError: (Diagnostic) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if display.errors.isEmpty {
            // Scrolls when it must: at the largest text sizes a medium sheet is shorter than its message.
            GeometryReader { proxy in
                ScrollView {
                    message.frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        } else {
            PreviewErrorList(errors: display.errors, onSelect: onSelectError)
        }
    }

    @ViewBuilder private var message: some View {
        switch display.status {
        case .building, .starting, .live:
            PreviewProgress(title: display.status == .building ? "Building preview…" : "Starting preview…")
        case .noPreviews:
            unavailable("No Previews", "eye.slash",
                        fileName.map { Text("Add a #Preview to \($0) to see it here.") }
                            ?? Text("Open a file with a #Preview to see it here."))
        case .buildFailed(let summary, _):
            unavailable("Preview Didn't Build", "exclamationmark.triangle", Text(verbatim: summary), action: ("Try Again", onRetry))
        case .paused:
            unavailable("Preview Paused", "pause.circle", Text("Resume to build it."), action: ("Resume", onResume))
        case .agentWorking:
            unavailable("Paused While the Agent Works", "sparkles", Text("The preview refreshes when the agent is done."))
        case .pausedAfterCrash:
            unavailable("Previews Are Paused", "pause.circle",
                        Text("The last preview build closed Appwright. Your code is saved."), action: ("Resume Previews", onResume))
        case .stopped(let reason):
            unavailable("The Preview Stopped", "exclamationmark.triangle", Text(verbatim: crashReason ?? reason.previewText),
                        action: ("Try Again", onRetry))
        }
    }

    private func unavailable(_ title: LocalizedStringResource, _ symbol: String, _ text: Text,
                             action: (title: LocalizedStringResource, perform: () -> Void)? = nil) -> some View {
        ContentUnavailableView {
            // At the largest text sizes the room goes to the words and the button.
            if dynamicTypeSize.isAccessibilitySize {
                Text(title).bold() // l10n: LocalizedStringResource
            } else {
                Label { Text(title) } icon: { Image(systemName: symbol) } // l10n: LocalizedStringResource
            }
        } description: {
            text
        } actions: {
            if let action {
                Button(action: action.perform) { Text(action.title) } // l10n: LocalizedStringResource
                    .buttonStyle(.bordered)
            }
        }
    }
}

/// The one look of "not there yet", for the build and for the start that follows it.
struct PreviewProgress: View {
    let title: LocalizedStringResource

    var body: some View {
        ProgressView {
            Text(title).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) // l10n: LocalizedStringResource
        }
            .padding()
    }
}

/// A failed build's errors, as in the Issues panel: tapping one shows its line.
struct PreviewErrorList: View {
    let errors: [Diagnostic]
    let onSelect: (Diagnostic) -> Void

    /// Where the rows' text starts.
    @ScaledMetric(relativeTo: .body) private var iconWidth = DiagnosticRow.iconWidth

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(errors.enumerated()), id: \.offset) { index, error in
                    if index > 0 { Divider().padding(.leading, DiagnosticRow.margin + iconWidth + DiagnosticRow.iconGap) }
                    DiagnosticRow(diagnostic: error) { onSelect(error) }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

private extension GuestSession.ExitReason {
    var previewText: String {
        switch self {
        case .crashed(let lastError): lastError ?? String(localized: "It crashed.")
        case .launchFailed(let message): GuestSession.displayDetail(message)
        case .replaced: String(localized: "Another app took its place.")
        case .stopped: String(localized: "It was stopped.")
        }
    }
}
