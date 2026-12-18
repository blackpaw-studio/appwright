import AgentKit
import EditRunKit
import SwiftUI

/// The preview of the open file: a trailing column at regular width, a sheet at compact. What it
/// shows is `PreviewPaneDisplay`'s decision; the guest stays clipped under the header.
struct PreviewPane: View {
    let driver: PreviewDriver<PreviewBuild>
    let launcher: GuestLauncher
    let projectID: UUID
    /// Covers the guest from a refresh's launch until the new guest has drawn.
    let still: PreviewStillModel
    /// In a sheet the grabber takes the top edge.
    let isSheet: Bool
    let onSelectError: (Diagnostic) -> Void

    /// Kept through failing rebuilds, so the list stays put while its errors are being fixed.
    @State private var isListingErrors = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.displayScale) private var displayScale

    private static let grabberHeight: CGFloat = 8
    /// The listed errors leave part of the preview in view.
    private static let errorListShare: CGFloat = 0.7
    private static let errorCard = RoundedRectangle(cornerRadius: 16, style: .continuous)

    var body: some View {
        if let display = driver.state.display {
            VStack(spacing: 0) {
                PreviewHeader(display: display, previews: driver.file?.previews ?? [], shownIndex: driver.state.pane?.target?.index,
                              isPaused: driver.state.pane?.pause != nil, showsProgress: showsHeaderProgress(display), onPick: driver.pick, onPauseToggle: togglePause,
                              isListingErrors: $isListingErrors)
                    .padding(.top, isSheet ? Self.grabberHeight : 0)
                Divider()
                canvas(display)
            }
            // The editor and the canvas are often the same white.
            .overlay(alignment: .leading) { if !isSheet { columnEdge } }
            .onChange(of: display.errors.isEmpty) { _, isFixed in if isFixed { isListingErrors = false } }
        } else {
            // The moment between the pane coming up and its driver opening.
            Color.clear
        }
    }

    private var columnEdge: some View {
        // Not a `Divider`: outside a stack that one is horizontal.
        Rectangle().fill(Color(.separator)).frame(width: 1 / displayScale).ignoresSafeArea()
    }

    private func togglePause() {
        if driver.state.pane?.pause == nil { driver.pause() } else { driver.resume() }
    }

    private func canvas(_ display: PreviewPaneDisplay) -> some View {
        Group {
            if let guest = hostedGuest, display.showsGuest {
                GuestContainer(guest: guest)
            } else {
                PreviewMessage(display: display, fileName: driver.file?.path, crashReason: crashReason, onResume: driver.resume,
                               onRetry: driver.retry, onSelectError: onSelectError)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { PreviewStillCover(model: still) }
        .overlay(alignment: .top) { errorList(display) }
        .clipped()
        // Not clipped: it runs on under the home indicator.
        .background(Color.previewCanvas)
    }

    /// A card over the preview rather than a list above it: the preview keeps its size, and so its layout.
    @ViewBuilder private func errorList(_ display: PreviewPaneDisplay) -> some View {
        if isListingErrors, display.showsGuest, !display.errors.isEmpty {
            GeometryReader { proxy in
                PreviewErrorList(errors: display.errors, onSelect: onSelectError)
                    .frame(maxHeight: proxy.size.height * Self.errorListShare)
                    .fixedSize(horizontal: false, vertical: true)
                    // Opaque: a preview's own colours would show through a material and tint the text.
                    .background(Color.previewCard)
                    .clipShape(Self.errorCard)
                    .overlay { Self.errorCard.strokeBorder(Color(.separator), lineWidth: 1 / displayScale) }
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
                    .padding(8)
            }
            .transition(reducesMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
        }
    }

    /// The canvas has its own progress until there is a preview, or a picture of the last one, to look at.
    private func showsHeaderProgress(_ display: PreviewPaneDisplay) -> Bool {
        display.isBusy && display.showsGuest && hostedGuest != nil && !(still.state.isCovering && still.image == nil)
    }

    /// The preview's guest, once it is running for this project.
    private var hostedGuest: UIViewController? {
        guard launcher.previewProjectID == projectID, launcher.presentation == .inline else { return nil }
        return launcher.guestController
    }

    private var crashReason: String? {
        guard let crash = launcher.previewCrash, crash.projectID == projectID else { return nil }
        let line = crash.report.summary.reasonLine
        return line.isEmpty ? nil : line
    }
}

extension Color {
    /// The background a preview draws on, so the edge its screen doesn't reach doesn't show. Dark has two: a preview gets the
    /// black of a full screen on an iPhone and the lighter one of a window on an iPad, wherever the pane itself is.
    static let previewCanvas = Color(uiColor: UIColor { traits in
        .systemBackground.resolvedColor(with: traits.modifyingTraits {
            $0.userInterfaceLevel = traits.userInterfaceIdiom == .pad ? .elevated : .base
        })
    })

    /// A card over it. In the dark a step lighter on both: in an iPad's column the plain colour would be the canvas's.
    static let previewCard = Color(uiColor: UIColor { traits in
        .secondarySystemBackground.resolvedColor(with: traits.modifyingTraits { $0.userInterfaceLevel = .elevated })
    })
}
