#if DEBUG
import AgentKit
import EditRunKit
import Foundation
import SwiftUI

/// Live previews spike (`-preview-e2e <mode>`), driven by `scripts/sim-preview-e2e.sh`. Works on a project made from the
/// bundled `Samples/previews` and goes through the real `BuildService`. Writes `Documents/preview-e2e/<mode>.json`, then
/// `DONE`; a missing `DONE` means the host crashed or hung.
///
///   builds     an app build, then a preview build of every `#Preview` in Gallery.swift
///   inline     hosts a preview in a pane and in a sheet, resizes both, and checks a normal Run still gets the cover
///   pane       the real ProjectView's preview pane: it fills, survives pane → sheet → pane, follows dark mode
///   arbitration  Run and a tests build while a preview build runs: they wait for it, the pane gives way, no preview replaces the app
///   session    the editor and a scripted agent drive the pane: typing, files, pause and two agent turns; then the host
///              dies in the middle of a preview build, and `session-resume` is the next launch
///   screens    every state of the pane, one screenshot each
///   relaunch   20 edit → build → relaunch cycles in the pane
///   stress     100 builds of half-typed sources in this process
///   timing     a warm-up, then 5 timed edits
///
/// `-embedded-runtime` runs the guests in LiveProcess instead of the simulator's stub (`GuestRuntimeFactory`).
@MainActor
struct PreviewE2E {
    static let flag = "-preview-e2e"
    static let projectName = "Previews E2E"
    static let file = "Gallery.swift"

    enum Mode: String {
        case builds, inline, pane, arbitration, relaunch, stress, timing, session, screens
        case sessionResume = "session-resume"

        /// Runs on the app's own project screen rather than the harness's.
        var showsEditor: Bool { [.pane, .arbitration, .session, .sessionResume, .screens].contains(self) }
    }

    let mode: Mode
    let harness = PreviewE2EHarness()

    static func fromLaunchArguments(_ args: [String]) -> PreviewE2E? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count, let mode = Mode(rawValue: args[i + 1]) else { return nil }
        return PreviewE2E(mode: mode)
    }

    /// The process's one scenario (and so one harness), however often SwiftUI rebuilds the screen showing it.
    static let current = fromLaunchArguments(DebugLaunch.arguments)

    var output: URL { Runner.live().documents.appendingPathComponent("preview-e2e") }

    func run(launcher: GuestLauncher) async {
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        do {
            switch mode {
            case .builds: try await runBuilds()
            case .inline: try await runInline(launcher)
            case .pane: try await runPane(launcher)
            case .arbitration: try await runArbitration(launcher)
            case .relaunch: try await runRelaunch(launcher)
            case .stress: try await runStress()
            case .timing: try await runTiming(launcher)
            case .session: try await runSession(launcher)
            case .screens: try await runScreens(launcher)
            case .sessionResume: try await resumeSession(launcher)
            }
        } catch {
            write(["error": "\(error)"])
        }
        FileManager.default.createFile(atPath: output.appendingPathComponent("DONE").path, contents: Data())
    }

    // MARK: builds

    private struct BuildRecord: Encodable {
        let index: Int
        let name: String?
        let status: String
        let detail: String?
        let appPath: String?
        let bundleId: String?
        let phases: [PhaseTiming]
    }

    private struct BuildsResult: Encodable {
        let appBuild: String
        let lastBuildBefore: String
        let lastBuildAfter: String
        let sourcesUnchanged: Bool
        let builds: [BuildRecord]
    }

    private func runBuilds() async throws {
        let workspace = try PreviewE2EWorkspace()
        let app = await workspace.build(.app)
        let before = workspace.lastBuildStamp
        let sources = try workspace.sources()
        var records: [BuildRecord] = []
        for block in PreviewScanner.scan(try workspace.text(of: Self.file)) {
            let outcome = await workspace.build(.preview(file: Self.file, index: block.index))
            records.append(BuildRecord(index: block.index, name: block.name, status: outcome.status.rawValue,
                                       detail: PreviewE2EWorkspace.detail(outcome), appPath: keepCopy(of: outcome.guest?.appPath, index: block.index),
                                       bundleId: outcome.guest?.bundleId, phases: outcome.phases))
        }
        write(BuildsResult(appBuild: app.status.rawValue, lastBuildBefore: before, lastBuildAfter: workspace.lastBuildStamp,
                           sourcesUnchanged: try workspace.sources() == sources, builds: records))
    }

    /// Preview run folders are pruned to the newest few as builds go, so the script installs a copy kept here.
    private func keepCopy(of appPath: String?, index: Int) -> String? {
        guard let appPath else { return nil }
        let source = URL(fileURLWithPath: appPath)
        let folder = output.appendingPathComponent("apps/\(index)")
        let copy = folder.appendingPathComponent(source.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: copy)
            return copy.path
        } catch {
            return nil
        }
    }

    func write(_ value: some Encodable) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(value).write(to: output.appendingPathComponent("\(mode.rawValue).json"), options: .atomic)
    }
}

/// The scenario's project and its builds.
@MainActor
final class PreviewE2EWorkspace {
    let store: ProjectStore
    let projectID: UUID
    private let service: BuildService
    private var buildNumber = 0

    init() throws {
        let paths = BuildPaths.live()
        store = ProjectStore(root: paths.projectsRoot, rootFiles: ProjectRootFile.agentRootFiles())
        service = BuildService(paths: paths)
        for stale in store.list().projects where stale.name == PreviewE2E.projectName { try store.delete(stale.id) }
        projectID = try store.create(name: PreviewE2E.projectName).id
        let samples = paths.resources.appendingPathComponent("Samples/previews")
        let names = try FileManager.default.contentsOfDirectory(atPath: samples.path).filter { $0.hasSuffix(".swift") }.sorted()
        try store.replaceSources(of: projectID, with: names.map {
            (name: $0, contents: try String(contentsOf: samples.appendingPathComponent($0), encoding: .utf8))
        })
    }

    var lastBuildStamp: String {
        guard let last = try? store.lastBuild(projectID) else { return "none" }
        return "\(last.finishedAt.timeIntervalSince1970) \(last.summary)"
    }

    private func url(of file: String) -> URL { store.directory(projectID).appendingPathComponent(file) }
    func text(of file: String) throws -> String { try String(contentsOf: url(of: file), encoding: .utf8) }
    func write(_ text: String, to file: String) throws { try text.write(to: url(of: file), atomically: true, encoding: .utf8) }
    func sources() throws -> [String: String] {
        try Dictionary(uniqueKeysWithValues: store.load(projectID).fileOrder.map { ($0, try text(of: $0)) })
    }

    func build(_ mode: BuildMode) async -> BuildOutcome {
        buildNumber += 1
        return await service.build(projectID: projectID, buildNumber: buildNumber, mode: mode)
    }

    static func detail(_ outcome: BuildOutcome) -> String? {
        let errors = outcome.diagnostics.filter { $0.severity == .error }
            .map { "\($0.file ?? "?"):\($0.line):\($0.column): \($0.message)" }
        return outcome.message ?? (errors.isEmpty ? nil : errors.joined(separator: " | "))
    }
}

/// The scenario's screen.
struct PreviewE2EView: View {
    @State var scenario: PreviewE2E
    @Environment(RuntimeServices.self) private var runtime

    var body: some View {
        Group {
            if scenario.mode.showsEditor {
                PreviewE2EPaneHost(harness: scenario.harness)
            } else {
                PreviewE2EHarnessView(harness: scenario.harness, launcher: runtime.launcher)
            }
        }
            // Not `.task`: the guest cover covers this screen, which cancels a task and starts it again when the cover
            // goes, and two copies of the scenario would then run against one launcher.
            .onAppear {
                guard scenario.harness.claimStart() else { return }
                // The app's own cover presenter, so "a normal Run still gets the cover" tests the shipping path.
                let presenter = GuestCoverPresenter(launcher: runtime.launcher)
                scenario.harness.presenter = presenter
                presenter.startObserving()
                Task { await scenario.run(launcher: runtime.launcher) }
            }
    }
}
#endif
