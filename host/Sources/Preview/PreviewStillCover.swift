import EditRunKit
import SwiftUI
import UIKit

/// Runs `PreviewStill` for one project's pane and keeps what it shows: the old preview's picture, decoded once.
/// It lives with the pane's owner, not the pane, which comes and goes as the preview moves between column and sheet.
@MainActor @Observable
final class PreviewStillModel {
    private(set) var state = PreviewStill.State() {
        didSet { if state.picture != oldValue.picture { image = state.picture.flatMap(UIImage.init(data:)) } }
    }
    private(set) var image: UIImage?

    /// Takes the picture of the running preview; set by the owner once it has its launcher.
    @ObservationIgnored var capture: @MainActor () async -> Data? = { nil }
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var timeout: Task<Void, Never>?

    init(sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.sleep = sleep
    }

    func send(_ event: PreviewStill.Event) {
        let (next, effects) = PreviewStill.reduce(state, event)
        state = next
        effects.forEach(perform)
    }

    private func perform(_ effect: PreviewStill.Effect) {
        switch effect {
        case .capture(let ticket):
            Task { send(.captured(await capture(), ticket: ticket)) }
        case .startTimeout(let ticket):
            timeout?.cancel()
            timeout = Task { [sleep] in
                try? await sleep(PreviewStill.coverTimeout)
                guard !Task.isCancelled else { return }
                send(.timedOut(ticket: ticket))
            }
        case .cancelTimeout:
            timeout?.cancel()
            timeout = nil
        }
    }
}

/// Sits above the guest while its launch hasn't drawn: the old preview's picture, or a plain placeholder. The guest is
/// composited out of process and shows black until its first frame, so nothing under this is ever shown.
struct PreviewStillCover: View {
    let model: PreviewStillModel

    var body: some View {
        if model.state.isCovering {
            // The picture overflows when the pane is shorter than it was: it is an overlay, clipped to the pane's own size.
            Color(.secondarySystemBackground)
                .overlay(alignment: .top) {
                    if let image = model.image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        ProgressView("Starting preview…").foregroundStyle(.secondary).frame(maxHeight: .infinity)
                    }
                }
                .clipped()
                // The picture is not the app: it takes no touches, and none reach the guest under it.
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Preview is refreshing")
        }
    }
}
