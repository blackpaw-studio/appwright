import AgentKit
import EditRunKit
import Foundation

/// The real pipeline behind the editor UI: `ProjectBuildModel` is the `ProjectBuilding`.
extension ProjectBuildModel: ProjectBuilding {
    func build(_ project: Project, onPhase: @escaping @MainActor (BuildPhase) -> Void) async -> BuildReport {
        guard let outcome = await build(projectID: project.id, onPhase: onPhase) else {
            return Self.refusedReport(notice ?? String(localized: "A build can't start right now."))
        }
        return Self.report(from: outcome)
    }

    /// Builds and installs without launching. The build is marked launched so a later `launchLastBuild()` (an agent
    /// turn that ends without building) can't open it. A cancelled caller gets a failure and nothing is installed.
    func rebuildForExport(_ project: Project, onPhase: @escaping @MainActor (BuildPhase) -> Void) async -> ExportRebuildResult {
        guard let outcome = await build(projectID: project.id, launch: false, onPhase: onPhase) else {
            return .failed(needsRestart ? BuildPipeline.relinkMessage : Self.busyExportMessage)
        }
        guard outcome.succeeded, let guest = outcome.guest else { return .failed(Self.exportFailureMessage(for: outcome)) }
        markLaunched(build: outcome)
        guard !Task.isCancelled else { return .failed(String(localized: "Export was cancelled.")) }
        do {
            try launcher.installWithoutLaunching(guest: guest, projectID: project.id)
            return .installed
        } catch let refusal as GuestLauncher.InstallRefusal {
            return .failed(refusal.message)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    static let busyExportMessage = String(localized: "Another build is running. Try again when it finishes.")

    /// What the export sheet says when a rebuild fails: plain words for the person exporting, not the agent.
    static func exportFailureMessage(for outcome: BuildOutcome) -> String {
        let errors = outcome.diagnostics.filter { $0.severity == .error }.count
        return switch outcome.status {
        case .busy: busyExportMessage
        case .needsRestart: BuildPipeline.relinkMessage
        case .sdkMissing: String(localized: "The iOS SDK this app builds with isn't installed. Get it in Settings, then try again.")
        case .compileFailed: String(localized: "The build failed with \(errors) errors. Fix them in the project, then try again.")
        default: outcome.message ?? String(localized: "The build failed. Try again.")
        }
    }

    static func report(from outcome: BuildOutcome) -> BuildReport {
        var timings = PhaseTimings()
        for timing in outcome.phases {
            let ms = Int(timing.milliseconds.rounded())
            switch timing.phase {
            case .frontend: timings.frontend = ms
            case .link: timings.link = ms
            case .package: timings.package = ms
            case .launch: timings.launch = ms
            }
        }
        let measured = outcome.footprintBeforeBytes > 0 && outcome.footprintAfterBytes > 0
        return BuildReport(succeeded: outcome.succeeded, diagnostics: outcome.diagnostics, timings: timings,
                           footprintBefore: measured ? outcome.footprintBeforeBytes : nil,
                           footprintAfter: measured ? outcome.footprintAfterBytes : nil,
                           failureMessage: outcome.message,
                           didRun: outcome.status != .busy && outcome.status != .sdkMissing
                               && !(outcome.status == .needsRestart && outcome.runIndexInProcess == 0),
                           missingSDKVersion: outcome.status == .sdkMissing ? outcome.missingSDKVersion : nil)
    }

    static func refusedReport(_ message: String) -> BuildReport {
        BuildReport(succeeded: false, diagnostics: [], timings: PhaseTimings(), failureMessage: message, didRun: false)
    }
}
