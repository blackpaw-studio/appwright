#if DEBUG
import AgentKit
import EditRunKit
import Foundation
import UIKit

/// Simulator scenario (`-entitlements-probe-e2e`): every project zip the script left in `Documents/entitlements-probe-e2e/in`
/// goes through the real import, Build & Run and export, as a tester would do by hand (`scripts/sim-export-e2e.sh`).
///
/// While a project's app is on screen it writes `<project>.running` and waits for the script to answer with
/// `<project>.shot`. Writes `<project>.ipa` for each, `entitlements-probe-e2e.json` and finally `DONE`.
@MainActor
final class EntitlementsProbeE2EScenario: ScriptedScenario {
    static let flag = "-entitlements-probe-e2e"

    struct Entry: Codable {
        let zip: String
        var name: String?
        var importIsClean: Bool?
        var hasEntitlements: Bool?
        var buildErrors: [String] = []
        var launchOutcome: String?
        var runtime: String?
        var ipaName: String?
        var error: String?
    }

    let openProjectID: UUID? = nil
    var initialTab: RootTab? { .apps }

    private let store: ProjectStore
    private let documents: URL
    private let folder: URL
    private let build: ProjectBuildModel
    private let probe: LaunchProbe
    private let serializer = ExportSerializer()
    private var didRun = false

    static func fromLaunchArguments(_ args: [String], store: ProjectStore, documents: URL,
                                    model: ProjectBuildModel) -> EntitlementsProbeE2EScenario? {
        guard args.contains(flag) else { return nil }
        return EntitlementsProbeE2EScenario(store: store, documents: documents, build: model)
    }

    private init(store: ProjectStore, documents: URL, build: ProjectBuildModel) {
        self.store = store
        self.documents = documents
        self.build = build
        folder = documents.appendingPathComponent("entitlements-probe-e2e")
        probe = LaunchProbe(launcher: build.launcher, presents: false)
    }

    func drive(_ model: ProjectEditorModel, showStatus: @escaping () -> Void) async {}

    func driveHome(launcher: GuestLauncher, reload: @escaping @MainActor () -> Void) async {
        guard !didRun else { return }
        didRun = true
        // The launch's cover takes the Apps tab off screen, which cancels the caller's task; run unstructured.
        await Task { await run() }.value
    }

    private func run() async {
        try? await Task.sleep(for: UIDemo.settle)
        let input = folder.appendingPathComponent("in")
        let zips = ((try? FileManager.default.contentsOfDirectory(at: input, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "zip" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        var entries: [Entry] = []
        for zip in zips {
            var entry = Entry(zip: zip.lastPathComponent)
            do { try await check(zip, into: &entry) } catch { entry.error = "\(error)" }
            build.launcher.stop()
            await waitUntil { build.launcher.runningProjectID == nil }
            build.launcher.back()
            await waitUntil { build.launcher.isCoverOnScreen == false }
            entries.append(entry)
        }
        finish(entries)
    }

    private func check(_ zip: URL, into entry: inout Entry) async throws {
        let extracted = FileManager.default.temporaryDirectory.appendingPathComponent("probe-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: extracted) }
        try ProjectZipExtractor.extract(zip: zip, to: extracted)
        let tree = try ImportTree.scan(directory: extracted)
        let mapping = try ImportMapper.map(tree, context: ImportContext(fallbackName: "Probe")).get()
        entry.importIsClean = mapping.report.isClean
        for stale in store.list().projects where stale.name == mapping.plan.name {
            _ = try? GuestInstaller(root: documents).uninstall(bundleId: stale.bundleID)
            try store.delete(stale.id)
        }
        let importer = ProjectImporter(store: store)
        let project = try importer.commitCopy(try importer.stage(mapping, from: tree))
        entry.name = project.name
        entry.hasEntitlements = store.rootFiles(in: project.id).contains(.entitlements)

        let outcome = await build.build(projectID: project.id)
        entry.buildErrors = (outcome?.diagnostics ?? []).filter { $0.severity == .error }
            .map { "\($0.file ?? "?"):\($0.line): \($0.message)" }
        entry.launchOutcome = LaunchProbe.launchOutcome(runDirectory: outcome?.runDirectory)
        entry.runtime = probe.runtimeName
        await showToScript(project.name)

        let ipa = try await ExportModel.export(project: project, store: store, installRoot: documents, serializer: serializer)
        try FileManager.default.copyItem(at: ipa, to: folder.appendingPathComponent(ipa.lastPathComponent))
        entry.ipaName = ipa.lastPathComponent
    }

    /// Holds the running app on screen until the script has its screenshot.
    private func showToScript(_ name: String) async {
        try? await Task.sleep(for: UIDemo.settle)
        FileManager.default.createFile(atPath: folder.appendingPathComponent("\(name).running").path, contents: Data())
        let answer = folder.appendingPathComponent("\(name).shot").path
        await waitUntil { FileManager.default.fileExists(atPath: answer) }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(20)
        while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
    }

    private func finish(_ entries: [Entry]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(entries) { try? data.write(to: folder.appendingPathComponent("entitlements-probe-e2e.json")) }
        try? build.log.write(to: folder.appendingPathComponent("build-log.txt"), atomically: true, encoding: .utf8)
        FileManager.default.createFile(atPath: folder.appendingPathComponent("DONE").path, contents: Data())
    }
}
#endif
