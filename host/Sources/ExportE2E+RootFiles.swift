#if DEBUG
import AgentKit
import EditRunKit
import Foundation
import UIKit

/// Simulator scenario (`-root-files-e2e -embedded-runtime`): a project with all three root files through Build & Run in
/// the real guest runtime and then export (`scripts/sim-export-e2e.sh`).
///
/// The guest writes what it reads from `Bundle.main` into its own Documents, and this side copies it out. While the app
/// is on screen it writes `running` and waits for the script's `shot`. Writes to `Documents/root-files-e2e/`: the
/// `.ipa`, the installed bundle's Info.plist and file names, the three files as written, `guest-report.json`,
/// `root-files-e2e.json` and finally `DONE`. The last step breaks Info.plist and records what the build says.
@MainActor
final class RootFilesE2EScenario: ScriptedScenario {
    static let flag = "-root-files-e2e"
    static let projectName = "Root Files E2E"
    private static let reportName = "root-files-e2e.json"

    struct Result: Codable {
        var error: String?
        var bundleID = ""
        var buildErrors: [String] = []
        var launchOutcome: String?
        var runtime: String?
        var buildNumber: Int?
        /// The lines of the build log about the protected keys the project sets.
        var protectedKeyWarnings: [String] = []
        var runLogMentionsEntitlements = false
        var ipaName: String?
        var sourceFilesUnchanged: Bool?
        // Info.plist broken on a known line.
        var brokenStatus: String?
        var brokenErrorFile: String?
        var brokenErrorLine: Int?
        var brokenErrorMessage: String?
        var buildNumberAfterBroken: Int?
    }

    let openProjectID: UUID? = nil
    var initialTab: RootTab? { .apps }

    private let store: ProjectStore
    private let documents: URL
    private let output: URL
    private let build: ProjectBuildModel
    private let probe: LaunchProbe
    private let serializer = ExportSerializer()
    private var didRun = false

    static func fromLaunchArguments(_ args: [String], store: ProjectStore, documents: URL,
                                    model: ProjectBuildModel) -> RootFilesE2EScenario? {
        guard args.contains(flag) else { return nil }
        return RootFilesE2EScenario(store: store, documents: documents, build: model)
    }

    private init(store: ProjectStore, documents: URL, build: ProjectBuildModel) {
        self.store = store
        self.documents = documents
        self.build = build
        output = documents.appendingPathComponent("root-files-e2e")
        probe = LaunchProbe(launcher: build.launcher, presents: false)
        try? FileManager.default.removeItem(at: output)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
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
        var result = Result()
        do { try await check(into: &result) } catch { result.error = "\(error)" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(result) { try? data.write(to: output.appendingPathComponent(Self.reportName)) }
        try? build.log.write(to: output.appendingPathComponent("build-log.txt"), atomically: true, encoding: .utf8)
        FileManager.default.createFile(atPath: output.appendingPathComponent("DONE").path, contents: Data())
    }

    private func check(into result: inout Result) async throws {
        let installer = GuestInstaller(root: documents)
        for stale in store.list().projects where stale.name == Self.projectName {
            _ = try? installer.uninstall(bundleId: stale.bundleID)
            try store.delete(stale.id)
        }
        let project = try store.create(name: Self.projectName)
        result.bundleID = project.bundleID
        try store.write(file: "ContentView.swift", contents: Self.contentView, in: project.id)
        let files = try Self.rootFiles()
        for (file, data) in files {
            try store.writeRootFile(file, data, in: project.id)
            try data.write(to: output.appendingPathComponent("source-\(file.rawValue)"))
        }

        let outcome = await build.build(projectID: project.id)
        result.buildErrors = (outcome?.diagnostics ?? []).filter { $0.severity == .error }
            .map { "\($0.file ?? "?"):\($0.line): \($0.message)" }
        result.protectedKeyWarnings = build.log.split(separator: "\n").map(String.init)
            .filter { $0.hasPrefix("Info.plist:") && $0.contains("warning:") }
        result.runLogMentionsEntitlements = build.log.contains("App.entitlements")
        result.launchOutcome = LaunchProbe.launchOutcome(runDirectory: outcome?.runDirectory)
        result.runtime = probe.runtimeName

        let installed = try installer.installed(bundleId: project.bundleID)
        result.buildNumber = installed.buildNumber
        let report = documents.appendingPathComponent("Data/Application/\(installed.guest.dataUUID)/Documents/\(Self.reportName)")
        await waitUntil { FileManager.default.fileExists(atPath: report.path) }
        try FileManager.default.copyItem(at: report, to: output.appendingPathComponent("guest-report.json"))
        await showToScript()

        build.launcher.stop()
        await waitUntil { build.launcher.runningProjectID == nil }
        build.launcher.back()
        await waitUntil { build.launcher.isCoverOnScreen == false }
        try FileManager.default.copyItem(at: installed.guest.appURL.appendingPathComponent("Info.plist"),
                                         to: output.appendingPathComponent("installed-Info.plist"))
        let names = try FileManager.default.subpathsOfDirectory(atPath: installed.guest.appURL.path).sorted()
        try Data(names.joined(separator: "\n").utf8).write(to: output.appendingPathComponent("installed-files.txt"))

        let ipa = try await ExportModel.export(project: project, store: store, installRoot: documents, serializer: serializer)
        try FileManager.default.copyItem(at: ipa, to: output.appendingPathComponent(ipa.lastPathComponent))
        result.ipaName = ipa.lastPathComponent
        result.sourceFilesUnchanged = try files.allSatisfy { try store.readRootFile($0.0, in: project.id) == $0.1 }

        try store.writeRootFile(.infoPlist, Data(Self.brokenPlist.utf8), in: project.id)
        let broken = await build.build(projectID: project.id)
        result.brokenStatus = broken?.status.rawValue
        let error = broken?.diagnostics.first { $0.severity == .error }
        result.brokenErrorFile = error?.file
        result.brokenErrorLine = error?.line
        result.brokenErrorMessage = error?.message
        result.buildNumberAfterBroken = try installer.installed(bundleId: project.bundleID).buildNumber
    }

    /// Holds the running app on screen until the script has its screenshot.
    private func showToScript() async {
        try? await Task.sleep(for: UIDemo.settle)
        FileManager.default.createFile(atPath: output.appendingPathComponent("running").path, contents: Data())
        let answer = output.appendingPathComponent("shot").path
        await waitUntil { FileManager.default.fileExists(atPath: answer) }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(20)
        while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
    }

    private static func rootFiles() throws -> [(ProjectRootFile, Data)] {
        let entitlements = try PropertyListSerialization.data(
            fromPropertyList: ["com.apple.security.application-groups": ["group.studio.blackpaw.probe"]],
            format: .xml, options: 0)
        return [(.infoPlist, Data(infoPlist.utf8)), (.entitlements, entitlements),
                (.appIcon, try ExportE2EScenario.iconPicture())]
    }

    /// The script holds the same values. The last three keys are protected, so Appwright's own values are kept.
    private static let infoPlist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <plist version="1.0">
    <dict>
        <key>CFBundleDisplayName</key><string>Files Demo</string>
        <key>CFBundleShortVersionString</key><string>3.2.1</string>
        <key>StudioBlackpawE2E</key><string>custom value</string>
        <key>UISupportedExternalAccessoryProtocols</key>
        <array><string>com.example.accessory</string></array>
        <key>NSCameraUsageDescription</key><string>The project's own camera words.</string>
        <key>CFBundleIdentifier</key><string>com.example.other</string>
        <key>CFBundleVersion</key><string>999</string>
        <key>MinimumOSVersion</key><string>12.0</string>
    </dict>
    </plist>

    """

    /// The closing tag of the string on line 5 is misspelled.
    private static let brokenPlist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <plist version="1.0">
    <dict>
        <key>CFBundleDisplayName</key>
        <string>Broken</strin>
    </dict>
    </plist>

    """

    private static let contentView = """
    import SwiftUI

    struct ContentView: View {
        static let keys = ["CFBundleDisplayName", "CFBundleShortVersionString", "StudioBlackpawE2E",
                           "UISupportedExternalAccessoryProtocols", "NSCameraUsageDescription",
                           "CFBundleIdentifier", "CFBundleVersion", "MinimumOSVersion"]
        static let values: [String: String] = Dictionary(uniqueKeysWithValues: keys.map { key in
            let value = Bundle.main.object(forInfoDictionaryKey: key)
            let text = (value as? [String])?.joined(separator: ",") ?? value as? String
            return (key, text ?? "(missing)")
        })

        var body: some View {
            List(Self.keys, id: \\.self) { key in
                VStack(alignment: .leading) {
                    Text(key).font(.caption)
                    Text(Self.values[key] ?? "")
                }
            }
            .task {
                let data = try? JSONEncoder().encode(Self.values)
                try? data?.write(to: URL.documentsDirectory.appending(path: "root-files-e2e.json"), options: .atomic)
            }
        }
    }

    """
}
#endif
