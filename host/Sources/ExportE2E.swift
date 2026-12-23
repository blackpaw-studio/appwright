#if DEBUG
import AgentKit
import EditRunKit
import Foundation
import UIKit

/// Simulator scenario (`-export-e2e`): the export path against a real build, in one process
/// (`scripts/sim-export-e2e.sh`).
///
/// Script: build a project through Build & Run and launch it once (so the installed copy has been through the
/// runtime's load path), then export it twice through the same packaging code the sheet uses. Writes
/// `Documents/export-e2e/<name>.ipa` (the second export), `export-e2e.json` and finally `DONE`. The script unpacks the
/// `.ipa` and checks the Mach-O type, the plist and the icon files; this side only records what it can see. A last export
/// with an `App.entitlements` in the project goes to `export-e2e/entitled/`, and one with an `AppIcon.png` to `image-icon/`.
/// This project keeps no `Info.plist`; `RootFilesE2EScenario` has one with all three files.
@MainActor
final class ExportE2EScenario: ScriptedScenario {
    static let flag = "-export-e2e"
    static let projectName = "Export E2E"

    struct Result: Codable {
        var error: String?
        var projectName: String
        var bundleID: String
        var installedBuildNumber: Int?
        /// Mach-O file type of the installed executable before and after the scenario patched it the way LiveContainer
        /// does (2 = MH_EXECUTE, 6 = MH_DYLIB).
        var installedFileTypeBefore: UInt32?
        var installedFileTypeAfterPatch: UInt32?
        var ipaName: String?
        var versions: [String]
        // Staleness guard, in the order the scenario produces them.
        var buildNumberAfterRun: Int?
        var freshnessAfterRun: String?
        var freshnessAfterEdit: String?
        var rebuildResult: String?
        var buildNumberAfterRebuild: Int?
        var freshnessAfterRebuild: String?
        /// The newest build number any launch used, before and after the rebuild: equal means the rebuild didn't launch.
        var launchedBuildBeforeRebuild: Int?
        var launchedBuildAfterRebuild: Int?
        var appRunningAfterRebuild: Bool?
        var freshnessWithoutStamp: String?
        // Entitlements: the same build exported again with an App.entitlements in the project.
        var freshnessWithEntitlements: String?
        var entitledIPAName: String?
        /// What the sheet would say for a file that isn't a property list.
        var malformedEntitlementsError: String?
        // Image icon: a bad AppIcon.png only warns in the build log; a good one replaces the drawn icons in an export.
        var badIconWarning: String?
        var imageIconIPAName: String?
    }

    let openProjectID: UUID? = nil
    var initialTab: RootTab? { .apps }

    private let store: ProjectStore
    private let documents: URL
    private let output: URL
    private let build: ProjectBuildModel
    private let serializer = ExportSerializer()
    private var didRun = false

    static func fromLaunchArguments(_ args: [String], store: ProjectStore, documents: URL,
                                    model: ProjectBuildModel) -> ExportE2EScenario? {
        guard args.contains(flag) else { return nil }
        return ExportE2EScenario(store: store, documents: documents, build: model)
    }

    private init(store: ProjectStore, documents: URL, build: ProjectBuildModel) {
        self.store = store
        self.documents = documents
        self.build = build
        output = documents.appendingPathComponent("export-e2e")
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
        var result = Result(error: nil, projectName: Self.projectName, bundleID: "", installedBuildNumber: nil,
                            installedFileTypeBefore: nil, installedFileTypeAfterPatch: nil, ipaName: nil, versions: [])
        do {
            let installer = GuestInstaller(root: documents)
            for stale in store.list().projects where stale.name == Self.projectName {
                _ = try? installer.uninstall(bundleId: stale.bundleID)
                try? store.delete(stale.id)
            }
            let project = try store.create(name: Self.projectName)
            result.bundleID = project.bundleID

            try store.writeRootFile(.appIcon, Data("not an image".utf8), in: project.id)
            await build.build(projectID: project.id)
            guard build.lastOutcome?.guest != nil else { throw E2EError("the build produced no guest package") }
            result.badIconWarning = build.log.split(separator: "\n").first { $0.contains("warning: AppIcon.png") }.map(String.init)
            build.launcher.back()
            await waitUntil { build.launcher.isCoverOnScreen == false }
            try? await Task.sleep(for: UIDemo.settle)

            // Before the patch below: the rebuild reinstalls the app, and the patch must hit the build that gets exported.
            try await checkStaleness(project: project, installer: installer, into: &result)

            let installed = try installer.installed(bundleId: project.bundleID)
            result.installedBuildNumber = installed.buildNumber

            // The simulator never patches, but a device does: LiveContainer rewrites the installed executable to
            // MH_DYLIB. Do the same here so the export is proven to come from the pristine snapshot.
            let executable = installed.guest.appURL.appendingPathComponent(installed.executable)
            result.installedFileTypeBefore = try Self.fileType(of: executable)
            try Self.setFileType(Self.machODylib, of: executable)
            result.installedFileTypeAfterPatch = try Self.fileType(of: executable)

            var last: URL?
            for _ in 0..<2 {
                let ipa = try await ExportModel.export(project: project, store: store, installRoot: documents, serializer: serializer)
                result.versions.append(try Self.bundleVersion(inIPA: ipa))
                last = ipa
            }
            if let last {
                result.ipaName = last.lastPathComponent
                try FileManager.default.copyItem(at: last, to: output.appendingPathComponent(last.lastPathComponent))
            }
            try store.deleteRootFile(.appIcon, in: project.id)
            try await exportWithEntitlements(project: project, into: &result)
            try await exportWithImageIcon(project: project, into: &result)
        } catch {
            result.error = "\(error)"
        }
        finish(result)
    }

    /// A built app is up to date; an edit makes it changed; a rebuild for export installs a newer build, up to date again,
    /// without launching it; and a snapshot with no sidecar is unknown.
    private func checkStaleness(project: Project, installer: GuestInstaller, into result: inout Result) async throws {
        func freshness() async -> String {
            String(describing: await ExportModel.inspect(project: project, store: store, installRoot: documents).freshness)
        }
        result.buildNumberAfterRun = try installer.installed(bundleId: project.bundleID).buildNumber
        result.freshnessAfterRun = await freshness()

        let file = project.fileOrder[0]
        try store.write(file: file, contents: try store.read(file: file, in: project.id) + "\n// edited\n", in: project.id)
        result.freshnessAfterEdit = await freshness()

        // The run's guest is still alive behind the cover; a rebuild for export won't replace a running app.
        build.launcher.stop()
        await waitUntil { build.launcher.runningProjectID == nil }
        result.launchedBuildBeforeRebuild = build.launcher.lastReport?.record.build
        let rebuilt = await build.rebuildForExport(try store.load(project.id)) { _ in }
        result.rebuildResult = "\(rebuilt)"
        result.buildNumberAfterRebuild = try installer.installed(bundleId: project.bundleID).buildNumber
        result.freshnessAfterRebuild = await freshness()
        result.launchedBuildAfterRebuild = build.launcher.lastReport?.record.build
        result.appRunningAfterRebuild = build.launcher.runningProjectID != nil

        // Entitlements are read at export, so adding them doesn't make the build stale.
        try store.writeRootFile(.entitlements, Data("<plist><dict/></plist>".utf8), in: project.id)
        result.freshnessWithEntitlements = await freshness()
        try store.deleteRootFile(.entitlements, in: project.id)

        let sidecar = documents.appendingPathComponent("Pristine/\(project.bundleID).json")
        try FileManager.default.removeItem(at: sidecar)
        result.freshnessWithoutStamp = await freshness()
    }

    /// `get-task-allow` and the number must be left out; the script checks what the signature holds.
    private static let entitlements: [String: Any] = [
        "com.apple.security.application-groups": ["group.studio.blackpaw.probe"],
        "com.apple.developer.game-center": true, "get-task-allow": true, "studio.blackpaw.number": 0,
    ]

    private func exportWithEntitlements(project: Project, into result: inout Result) async throws {
        func export() async throws -> URL {
            try await ExportModel.export(project: project, store: store, installRoot: documents, serializer: serializer)
        }
        let source = try PropertyListSerialization.data(fromPropertyList: Self.entitlements, format: .xml, options: 0)
        try store.writeRootFile(.entitlements, source, in: project.id)
        let ipa = try await export()
        guard try store.readRootFile(.entitlements, in: project.id) == source else { throw E2EError("the export changed App.entitlements") }
        let folder = output.appendingPathComponent("entitled")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: ipa, to: folder.appendingPathComponent(ipa.lastPathComponent))
        result.entitledIPAName = ipa.lastPathComponent

        try store.writeRootFile(.entitlements, Data("<plist><dict>".utf8), in: project.id)
        do { _ = try await export() } catch { result.malformedEntitlementsError = error.localizedDescription }
        try store.deleteRootFile(.entitlements, in: project.id)
    }

    private func exportWithImageIcon(project: Project, into result: inout Result) async throws {
        try store.writeRootFile(.appIcon, try Self.iconPicture(), in: project.id)
        let ipa = try await ExportModel.export(project: project, store: store, installRoot: documents, serializer: serializer)
        let folder = output.appendingPathComponent("image-icon")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: ipa, to: folder.appendingPathComponent(ipa.lastPathComponent))
        result.imageIconIPAName = ipa.lastPathComponent
        try store.deleteRootFile(.appIcon, in: project.id)
    }

    /// Half pure green, half transparent, through the same normalizing the Edit Icon sheet does: the script checks the colours.
    static func iconPicture() throws -> Data {
        let size = CGSize(width: 1_200, height: 1_200)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor(red: 0, green: 1, blue: 0, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: size.width / 2, height: size.height))
        }
        return try AppIconImage.normalize(picture).png
    }

    private static let machODylib: UInt32 = 6
    private static let fileTypeOffset: UInt64 = 12

    private static func fileType(of executable: URL) throws -> UInt32 {
        let handle = try FileHandle(forReadingFrom: executable)
        defer { try? handle.close() }
        try handle.seek(toOffset: fileTypeOffset)
        guard let word = try handle.read(upToCount: 4), word.count == 4 else { throw E2EError("short Mach-O header") }
        return word.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
    }

    private static func setFileType(_ type: UInt32, of executable: URL) throws {
        let handle = try FileHandle(forUpdating: executable)
        defer { try? handle.close() }
        try handle.seek(toOffset: fileTypeOffset)
        try handle.write(contentsOf: withUnsafeBytes(of: type.littleEndian) { Data($0) })
    }

    private struct E2EError: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    /// `CFBundleVersion` out of the exported archive. Entries are stored uncompressed, so the plist's text is in the
    /// archive verbatim and a text search finds it without an unzip.
    private static func bundleVersion(inIPA ipa: URL) throws -> String {
        let data = try Data(contentsOf: ipa)
        let text = String(decoding: data, as: UTF8.self)
        guard let key = text.range(of: "<key>CFBundleVersion</key>"),
              let open = text.range(of: "<string>", range: key.upperBound..<text.endIndex),
              let close = text.range(of: "</string>", range: open.upperBound..<text.endIndex)
        else { throw E2EError("no CFBundleVersion in the archive") }
        return String(text[open.upperBound..<close.lowerBound])
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(20)
        while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
    }

    private func finish(_ result: Result) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(result) { try? data.write(to: output.appendingPathComponent("export-e2e.json")) }
        try? build.log.write(to: output.appendingPathComponent("build-log.txt"), atomically: true, encoding: .utf8)
        FileManager.default.createFile(atPath: output.appendingPathComponent("DONE").path, contents: Data())
    }
}
#endif
