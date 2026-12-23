import AgentKit
import EditRunKit
import SwiftUI

/// The pane's header: which preview it shows and how that stands against the source, with the controls on the right. Its
/// height stays the same through a refresh, so the preview under it doesn't move as the user types.
struct PreviewHeader: View {
    let display: PreviewPaneDisplay
    let previews: [PreviewBlock]
    let shownIndex: Int?
    let isPaused: Bool
    /// Off while the canvas shows the same progress at its centre.
    let showsProgress: Bool
    let onPick: (PreviewBlock) -> Void
    let onPauseToggle: () -> Void
    /// The failed build's errors are listed over the preview.
    @Binding var isListingErrors: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var pauseDiameter: CGFloat = 36

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        title
                        Spacer(minLength: 0)
                        controls
                    }
                    status.lineLimit(2)
                }
            } else {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        title
                        status.lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    controls
                }
            }
        }
        .frame(minHeight: Self.minimumTarget)
        .padding(.horizontal)
        .padding(.vertical, 6)
        // Like the system's bars, it stops growing before it takes the preview's place; its buttons show large on a long press.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    // MARK: Which preview

    private var shownTitle: String {
        shownIndex.flatMap { index in previews.first { $0.index == index }.map(Self.title) } ?? String(localized: "Preview", comment: "Noun: a SwiftUI #Preview with no name of its own")
    }

    static func title(of block: PreviewBlock) -> String { block.name ?? String(localized: "Preview \(String(block.index + 1))") }

    @ViewBuilder private var title: some View {
        if previews.count > 1 {
            Menu {
                Picker("Preview", selection: Binding(get: { shownIndex }, set: { index in
                    if let block = previews.first(where: { $0.index == index }) { onPick(block) }
                })) {
                    ForEach(previews, id: \.index) {
                        Text(Self.title(of: $0)).tag(Optional($0.index)) // l10n: title(of:)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(shownTitle).font(.headline).lineLimit(1) // l10n: shownTitle
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .foregroundStyle(Color.primary)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Preview: \(shownTitle)")
            .accessibilityHint("Picks another preview in this file")
        } else {
            Text(shownTitle).font(.headline).lineLimit(1).accessibilityAddTraits(.isHeader) // l10n: shownTitle
        }
    }

    // MARK: How it stands

    private var status: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if let symbol = display.status.symbol {
                Image(systemName: symbol.name).foregroundStyle(symbol.color).imageScale(.small)
            }
            Text(display.status.text) // l10n: PreviewPaneDisplay.Status
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(display.status.text) // l10n: PreviewPaneDisplay.Status
        .accessibilityAddTraits(.updatesFrequently)
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .opacity(showsProgress ? 1 : 0)
                .animation(.default, value: showsProgress)
                // The status line says it already.
                .accessibilityHidden(true)
            // With no preview up the errors fill the pane by themselves.
            if display.showsGuest, !display.errors.isEmpty {
                Button { withAnimation(.snappy) { isListingErrors.toggle() } } label: {
                    Label("\(display.errors.count)", systemImage: Diagnostic.Severity.error.symbol)
                        .labelStyle(.titleAndIcon)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .tint(.red)
                .frame(minHeight: Self.minimumTarget)
                .accessibilityLabel("Preview errors: \(display.errors.count)")
                .accessibilityHint(isListingErrors ? Text("Hides them") : Text("Lists them"))
                .accessibilityShowsLargeContentViewer()
            }
            // It keeps its place in a file without previews, so the header keeps its height.
            pauseButton
                .opacity(hasNothingToPause ? 0 : 1)
                .disabled(hasNothingToPause)
                .accessibilityHidden(hasNothingToPause)
        }
        .fixedSize()
    }

    private var hasNothingToPause: Bool { display.status == .noPreviews }

    private var pauseButton: some View {
        Button(action: onPauseToggle) {
            Label(isPaused ? "Resume Preview" : "Pause Preview", systemImage: isPaused ? "play.fill" : "pause.fill")
                .labelStyle(.iconOnly)
                .fontWeight(.semibold)
                .frame(width: min(pauseDiameter, Self.maximumPauseDiameter), height: min(pauseDiameter, Self.maximumPauseDiameter))
                // The bordered style's own circle is white on an iPhone's light sheet, where it can't be seen.
                .background(Color(.tertiarySystemFill), in: .circle)
                .frame(minWidth: Self.minimumTarget, minHeight: Self.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityHint(isPaused ? "Refreshes it with your edits again" : "Keeps it as it is while you edit")
        .accessibilityShowsLargeContentViewer()
    }

    private static let minimumTarget: CGFloat = 44
    /// The largest text sizes would take the width from the preview's name. Touching and holding the button enlarges it.
    private static let maximumPauseDiameter: CGFloat = 60
}

private extension PreviewPaneDisplay.Status {
    var symbol: (name: String, color: Color)? {
        switch self {
        case .noPreviews, .building, .starting, .live: nil
        case .buildFailed: (Diagnostic.Severity.error.symbol, .red)
        case .paused, .pausedAfterCrash: ("pause.circle.fill", .secondary)
        case .agentWorking: ("sparkles", .secondary)
        case .stopped: ("exclamationmark.triangle.fill", .orange)
        }
    }
}
