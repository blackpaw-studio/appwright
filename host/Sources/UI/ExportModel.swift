import AgentKit
import EditRunKit
import Foundation
import Observation
import os

/// What the sheet learns when it opens: which build it would package and whether the project has moved on from it.
struct ExportInspection: Equatable, Sendable {
    var build: ExportFlow.BuildInfo?
    var freshness: ExportFreshness
}

/// Drives the export sheet: inspect the saved build, optionally rebuild it, package the pristine snapshot off the main
/// actor and hand back the `.ipa`. The state lives in `ExportFlow`; this performs its effects. The work is closures so
/// screenshot scenes can show any state without building or packaging anything.
@MainActor @Observable
final class ExportModel {
    typealias Inspect = @MainActor () async -> ExportInspection
    /// Builds and installs; the argument reports the phase text as it changes.
    typealias Rebuild = @MainActor (@escaping @MainActor (String) -> Void) async -> ExportRebuildResult
    typealias Package = @MainActor () async throws -> URL

    private(set) var flow: ExportFlow
    @ObservationIgnored private let inspect: Inspect
    @ObservationIgnored private let rebuild: Rebuild
    @ObservationIgnored private let package: Package
    @ObservationIgnored private var task: Task<Void, Never>?

    init(flow: ExportFlow = ExportFlow(), inspect: @escaping Inspect, rebuild: @escaping Rebuild, package: @escaping Package) {
        self.flow = flow
        self.inspect = inspect
        self.rebuild = rebuild
        self.package = package
    }

    /// Reads the saved build and compares it with the project. A no-op once that has happened (or a scene froze a state).
    func start() async {
        guard flow.freshness == .checking, !flow.isCancelled else { return }
        let found = await inspect()
        flow.reduce(.inspected(build: found.build, freshness: found.freshness))
    }

    func perform(_ action: ExportFlow.Action) {
        guard flow.reduce(.perform(action)) else { return }
        task = Task {
            if action == .rebuildAndExport {
                let canExport = await rebuildAndInspect()
                guard canExport else { return }
            }
            await runPackage()
        }
    }

    /// False when the rebuild failed or the sheet closed: nothing should be exported.
    private func rebuildAndInspect() async -> Bool {
        let result = await rebuild { [weak self] text in self?.flow.reduce(.rebuildPhase(text)) }
        switch result {
        case .failed(let message):
            flow.reduce(.rebuildFailed(message))
            return false
        case .installed:
            let found = await inspect()
            return flow.reduce(.rebuilt(build: found.build, freshness: found.freshness))
        }
    }

    private func runPackage() async {
        do {
            let url = try await package()
            try Task.checkCancellation()
            flow.reduce(.exportSucceeded(url))
        } catch is CancellationError {
            // Dismissed: nothing to show.
        } catch let error as ExportError {
            flow.reduce(.exportFailed(error.userMessage))
        } catch {
            flow.reduce(.exportFailed(ExportError.failed(error.localizedDescription).userMessage))
        }
    }

    /// The sheet went off screen. A real dismissal stops what it started: a compile can't be interrupted, so it finishes,
    /// but nothing is installed or exported afterwards; a packaging job still waiting never starts and a running one stops
    /// at its next chunk. A guest's cover (`isCovered`) hides the sheet without closing it, so it keeps going.
    func sheetHidden(isCovered: Bool) {
        guard flow.reduce(.dismissed(isCovered: isCovered)) else { return }
        task?.cancel()
        task = nil
    }

    // MARK: Live

    nonisolated private static let log = Logger(subsystem: "studio.blackpaw.appwright", category: "export")

    static var exportsDirectory: URL { URL.cachesDirectory.appending(path: "Exports", directoryHint: .isDirectory) }

    /// The real export for `project`, or a scripted one when a screenshot scene asks for it.
    static func make(project: Project, env: EditorEnvironment) -> ExportModel {
        if let demo = env.scenario?.exportDemo { return demo.model() }
        return ExportModel(
            inspect: { await inspect(project: project, env: env) },
            rebuild: { onPhase in
                // Build Settings are written to the store, not to the editor's copy of the project.
                let current = (try? env.store.load(project.id)) ?? project
                return await env.builder.rebuildForExport(current) { onPhase($0.title) }
            },
            package: {
                try await export(project: project, store: env.store, installRoot: env.installRoot, serializer: env.exportSerializer)
            })
    }

    /// Reads the saved snapshot and compares its recorded digest with the project as it is now, without building.
    /// Pending editor autosaves are flushed first so the comparison sees what the user last typed.
    static func inspect(project: Project, env: EditorEnvironment) async -> ExportInspection {
        await env.builder.flushPendingEdits?()
        return await inspect(project: project, store: env.store, installRoot: env.installRoot)
    }

    /// The comparison itself, shared with the `-export-e2e` scenario, which has no `EditorEnvironment`.
    static func inspect(project: Project, store: ProjectStore, installRoot: URL) async -> ExportInspection {
        guard let pristine = try? GuestInstaller(root: installRoot).pristine(bundleId: project.bundleID) else {
            return ExportInspection(build: nil, freshness: .unknown)
        }
        let build = ExportFlow.BuildInfo(number: pristine.buildNumber, date: pristine.stamp?.builtAt)
        let current = (try? store.load(project.id)) ?? project
        let inputs = try? store.buildInputs(for: current)
        let digest = await Task.detached { inputs.flatMap { try? InputsDigest.compute($0) } }.value
        return ExportInspection(build: build, freshness: .compare(recorded: pristine.stamp?.inputsDigest, current: digest))
    }

    /// The packaging path itself, shared with the `-export-e2e` scenario, which has no `EditorEnvironment`. Icons are
    /// drawn here (`ImageRenderer` needs the main actor); everything that touches guest-owned files (reading the
    /// installed bundle's plists, walking and zipping it) runs in the serializer's job, off the main actor.
    static func export(project: Project, store: ProjectStore, installRoot: URL, serializer: ExportSerializer) async throws -> URL {
        let projectDirectory = store.directory(project.id)
        let icons = try await AppIconRenderer.pngData(for: project.icon, projectDirectory: projectDirectory,
                                                      pixelSizes: ExportIcon.files.map(\.pixels))
        let exportsDir = ExportCache.directory(for: project.id, in: exportsDirectory)
        let usage = ExportPlist.usageDescriptions(from: Bundle.main.infoDictionary ?? [:])
        let bundleID = project.bundleID
        let name = project.name
        return try await serializer.run {
            // The pristine snapshot, not the installed copy: LiveContainer patches that one in place (MH_DYLIB).
            let pristine: PristineApp
            do { pristine = try GuestInstaller(root: installRoot).pristine(bundleId: bundleID) }
            catch { throw ExportError.needsRebuild }
            // Read now, like the icon: entitlements apply to the export, not to the build.
            let signing = try exportSigning(projectDirectory: projectDirectory)
            let sequence = try ProjectStore.nextExportSequence(in: projectDirectory)
            let version = ExportVersion.bundleVersion(buildNumber: pristine.buildNumber ?? 0, exportSequence: sequence)
            let exporter = IPAExporter(exportsDir: exportsDir,
                                       icons: { pixels in
                                           guard let data = icons[pixels] else { throw ExportError.failed("missing icon") }
                                           return data
                                       },
                                       usage: usage, signing: signing)
            return try exporter.export(app: pristine.appURL, appName: name, bundleVersion: version,
                                       projectInfoPlist: pristine.stamp?.projectInfoPlist)
        }
    }

    /// Nil when the project has no `App.entitlements`, or none that an app can carry: the executable is then exported as built.
    nonisolated private static func exportSigning(projectDirectory: URL) throws -> ExportSigning? {
        guard let data = try ProjectRootFile.entitlements.read(in: projectDirectory) else { return nil }
        let plan = try EntitlementsPolicy.plan(data)
        for dropped in plan.dropped { log.notice("left out entitlement \(dropped.key): \(String(describing: dropped.reason), privacy: .public)") }
        return plan.kept.map { kept in
            ExportSigning(entitlements: kept) { copy, bundleID, entitlements in
                try LCRuntimeBridge.signForExport(copy, bundleID: bundleID, entitlements: entitlements)
            }
        }
    }
}

/// Screenshot scenes: the export sheet frozen in one state.
enum ExportDemo: Equatable {
    case upToDate, changed, unknown, rebuilding, rebuildFailed, exporting, failed, ready

    private static let file = URL(fileURLWithPath: "/dev/null")
    private static let build = ExportFlow.BuildInfo(number: 7, date: Date().addingTimeInterval(-3 * 3_600))

    @MainActor func model() -> ExportModel {
        let inspection = ExportInspection(build: Self.build, freshness: freshness)
        var flow = ExportFlow()
        flow.reduce(.inspected(build: inspection.build, freshness: inspection.freshness))
        switch self {
        case .upToDate, .changed, .unknown: break
        case .rebuilding:
            flow.reduce(.perform(.rebuildAndExport))
            flow.reduce(.rebuildPhase(BuildPhase.link.title))
        case .rebuildFailed:
            flow.reduce(.perform(.rebuildAndExport))
            flow.reduce(.rebuildFailed("The build failed with 2 errors. Fix them in the project, then try again."))
        case .exporting: flow.reduce(.perform(.export))
        case .failed:
            flow.reduce(.perform(.export))
            flow.reduce(.exportFailed(ExportError.failed("the disk is full.").userMessage))
        case .ready:
            flow.reduce(.perform(.export))
            flow.reduce(.exportSucceeded(Self.file))
        }
        return ExportModel(flow: flow, inspect: { inspection },
                           rebuild: { _ in .installed }, package: { Self.file })
    }

    private var freshness: ExportFreshness {
        switch self {
        case .changed, .rebuilding, .rebuildFailed: .changed
        case .unknown: .unknown
        default: .upToDate
        }
    }
}
