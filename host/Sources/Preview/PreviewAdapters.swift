import EditRunKit
import Foundation

/// What a successful preview build hands to the launcher.
struct PreviewBuild: Sendable {
    let guest: GuestPackage
    let runDirectory: URL
    let projectID: UUID
}

/// Compiles previews of one project with the app's `BuildService`, in `BuildMode.preview`. Previews count builds apart
/// from the app (`BuildCounter.preview`), so "Built #N" doesn't move.
@MainActor
final class PreviewBuildAdapter: PreviewBuilding {
    private let service: BuildService
    private let projectID: UUID
    private let nextBuildNumber: @Sendable () -> Int

    init(service: BuildService, projectID: UUID, nextBuildNumber: @escaping @Sendable () -> Int = { BuildCounter.preview.next() }) {
        self.service = service
        self.projectID = projectID
        self.nextBuildNumber = nextBuildNumber
    }

    func build(_ target: PreviewSession.Target) async -> PreviewBuildAttempt<PreviewBuild> {
        let outcome = await service.build(projectID: projectID, buildNumber: nextBuildNumber(),
                                          mode: .preview(file: target.file, index: target.index))
        switch outcome.status {
        case .busy:
            return .busy
        case .succeeded:
            guard let guest = outcome.guest, let run = outcome.runDirectoryURL else {
                return .failed(summary: "The preview build produced no app.")
            }
            return .built(PreviewBuild(guest: guest, runDirectory: run, projectID: projectID))
        default:
            return .failed(summary: Self.summary(of: outcome))
        }
    }

    /// The first error as the editor would show it, else the pipeline's own message.
    static func summary(of outcome: BuildOutcome) -> String {
        if let error = outcome.diagnostics.first(where: { $0.severity == .error }) {
            return error.message
        }
        return outcome.message ?? "The preview didn't build."
    }
}

/// Runs built previews in the one guest, through `GuestLauncher.launchPreview`.
@MainActor
final class GuestPreviewLauncher: PreviewLaunching {
    private let launcher: GuestLauncher

    init(launcher: GuestLauncher) { self.launcher = launcher }

    /// `launchPreview` records the launch before its first suspension, so `stopGuest` can always end it. There's no
    /// drawn signal yet (step 4), so the guest's first scene counts as drawn.
    func launch(_ product: PreviewBuild, onDrawn: @escaping @MainActor () -> Void) async -> GuestSession.ExitReason {
        await launcher.launchPreview(guest: product.guest, projectID: product.projectID, runDirectory: product.runDirectory,
                                     onFirstScene: onDrawn)
    }

    /// Ends the preview when there is one; otherwise the app: opening the pane replaces whatever guest runs.
    func stopGuest() {
        if launcher.previewProjectID != nil { launcher.stopPreview() } else { launcher.stop() }
    }
}
