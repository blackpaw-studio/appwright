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
                return .failed(summary: String(localized: "The preview build produced no app."))
            }
            return .built(PreviewBuild(guest: guest, runDirectory: run, projectID: projectID))
        default:
            return .failed(summary: Self.summary(of: outcome), errors: outcome.diagnostics.filter { $0.severity == .error })
        }
    }

    /// The first error as the editor would show it, else the pipeline's own message.
    static func summary(of outcome: BuildOutcome) -> String {
        if let error = outcome.diagnostics.first(where: { $0.severity == .error }) {
            return error.message
        }
        return outcome.message ?? String(localized: "The preview didn't build.")
    }
}

/// Runs built previews in the one guest, through `GuestLauncher.launchPreview`.
@MainActor
final class GuestPreviewLauncher: PreviewLaunching {
    private let launcher: GuestLauncher

    init(launcher: GuestLauncher) { self.launcher = launcher }

    /// `launchPreview` records the launch before its first suspension, so `stopGuest` can always end it. Drawn is the
    /// guest's first committed frame, not its first scene.
    func launch(_ product: PreviewBuild, onDrawn: @escaping @MainActor () -> Void) async -> GuestSession.ExitReason {
        await launcher.launchPreview(guest: product.guest, projectID: product.projectID, runDirectory: product.runDirectory,
                                     onDrawn: onDrawn)
    }

    /// Ends the preview, and only the preview: with none left, the guest that runs is the app that replaced it, and
    /// closing the pane must not take that down.
    func stopGuest() { launcher.stopPreview() }
}
