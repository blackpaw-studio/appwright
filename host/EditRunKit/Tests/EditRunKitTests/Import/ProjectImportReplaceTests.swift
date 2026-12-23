import Testing
import Foundation
@testable import AgentKit
@testable import EditRunKit

@Suite struct ProjectImportReplaceTests {
    private let fx: ImportFixture
    private let original: Project

    /// A local project with the bundle ID the fixture archive carries, and its own sources, assets, pins, notes,
    /// settings and a chat.
    init() throws {
        fx = try ImportFixture(suite: "ProjectImportReplaceTests")
        let tree = ImportFixture.shareSourceTree(name: "Local")
        let staged = try ProjectImporter(store: fx.store).stage(try fx.mapping(tree), from: tree)
        guard case .created(let created) = try ProjectImporter(store: fx.store).commitNew(staged) else {
            throw ImportError.writeFailed("setup")
        }
        let id = created.id
        _ = try fx.store.replaceSources(of: id, with: [("Main.swift", "@main struct Local {}"), ("Old.swift", "// old")])
        try fx.store.assetStore(for: id).write(name: "old.json", data: Data("{\"old\":1}".utf8))
        try Data(#"{"version":1,"requirements":[],"pins":[]}"#.utf8).write(to: fx.store.directory(id).appendingPathComponent("Packages.resolved"))
        try ProjectNotes(projectDir: fx.store.directory(id)).write("local notes")
        var build = BuildSettings.default
        build.customFlags = ["LOCAL"]
        try fx.store.setBuildSettings(id, build)
        try fx.store.setAllowedDomains(id, ["local.example.com"])
        try Data("chat".utf8).write(to: fx.store.directory(id).appendingPathComponent("agent/thread.json"))
        original = try fx.store.load(id)
    }

    private func stageIncoming() throws -> StagedImport {
        let tree = ImportFixture.shareSourceTree(name: "Incoming")
        return try fx.importer.stage(try fx.mapping(tree), from: tree)
    }

    /// Every file under the project folder except checkpoints, by relative path.
    private func contents(of id: UUID) throws -> [String: Data] {
        let dir = fx.store.directory(id)
        var result: [String: Data] = [:]
        let enumerator = try #require(FileManager.default.enumerator(atPath: dir.path))
        while let path = enumerator.nextObject() as? String {
            guard !path.hasPrefix("agent/checkpoints"), !path.hasPrefix("agent/snapshots") else { continue }
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: dir.appendingPathComponent(path).path, isDirectory: &isDirectory)
            if !isDirectory.boolValue { result[path] = try Data(contentsOf: dir.appendingPathComponent(path)) }
        }
        return result
    }

    @Test func replaceSwapsTheContentAndKeepsIdentityAndChats() throws {
        defer { fx.cleanUp() }
        let staged = try stageIncoming()
        let result = try fx.importer.commitReplace(staged, into: original.id)
        let project = try fx.store.load(original.id)
        #expect(project.id == original.id && project.bundleID == original.bundleID)
        #expect(project.name == "Local" && project.icon == original.icon)
        #expect(project.fileOrder == ["App.swift", "View.swift"])
        #expect(project.allowedDomains == ["api.example.com"] && project.build == .default)
        #expect(Set(fx.store.assetStore(for: original.id).list().map(\.name)) == ["data.json", "Sounds/click.json"])
        #expect(ProjectNotes(projectDir: fx.store.directory(original.id)).read() == "remember")
        #expect(try Data(contentsOf: fx.store.directory(original.id).appendingPathComponent("agent/thread.json")) == Data("chat".utf8))
        #expect(fx.store.list().projects.count == 1)
        #expect(fx.stagingContents().isEmpty)
        #expect(AgentSnapshotStore(store: fx.store, projectID: original.id).list().contains { $0.id == result.checkpointID })
    }

    @Test func restoringTheCheckpointUndoesTheReplaceExactly() throws {
        defer { fx.cleanUp() }
        let before = try contents(of: original.id)
        let result = try fx.importer.commitReplace(try stageIncoming(), into: original.id)
        _ = try AgentSnapshotStore(store: fx.store, projectID: original.id).restore(id: result.checkpointID)
        var after = try contents(of: original.id)
        // The manifest is compared as a project: its JSON is rewritten on every save.
        #expect(try fx.store.load(original.id) == original)
        after["project.json"] = before["project.json"]
        #expect(after == before)
    }

    @Test func importAsCopyLeavesTheOriginalByteIdentical() throws {
        defer { fx.cleanUp() }
        let before = try contents(of: original.id)
        let staged = try stageIncoming()
        guard case .collision = try fx.importer.commitNew(staged) else { Issue.record("expected a collision"); return }
        let copy = try fx.importer.commitCopy(staged)
        #expect(copy.id != original.id && copy.bundleID != original.bundleID)
        #expect(OrphanSweep.isProjectBundleID(copy.bundleID))
        #expect(try contents(of: original.id) == before)
        #expect(fx.store.list().projects.count == 2)
    }

    @Test func aFailureWhileSwappingAssetsRestoresTheOriginal() throws {
        defer { fx.cleanUp() }
        let before = try contents(of: original.id)
        var importer = fx.importer
        importer.replaceStepHook = { step in if step == .assets { throw CocoaError(.fileWriteUnknown) } }
        #expect(throws: (any Error).self) { try importer.commitReplace(try stageIncoming(), into: original.id) }
        var after = try contents(of: original.id)
        #expect(try fx.store.load(original.id) == original)
        after["project.json"] = before["project.json"]
        #expect(after == before)
        #expect(fx.stagingContents().isEmpty)
    }

    @Test func aRollbackTakesNoExtraCheckpointAndRemovesTheBeforeImportOne() throws {
        defer { fx.cleanUp() }
        let snapshots = AgentSnapshotStore(store: fx.store, projectID: original.id)
        let before = snapshots.list().map(\.id)
        var importer = fx.importer
        importer.replaceStepHook = { step in if step == .packages { throw CocoaError(.fileWriteOutOfSpace) } }
        #expect(throws: ImportReplaceError.self) { try importer.commitReplace(try stageIncoming(), into: original.id) }
        #expect(snapshots.list().map(\.id) == before)
        #expect(try fx.store.load(original.id) == original)
    }

    @Test func aFailedRollbackNamesTheBeforeImportCheckpoint() throws {
        defer { fx.cleanUp() }
        let checkpoints = fx.store.directory(original.id).appendingPathComponent("agent/checkpoints")
        var importer = fx.importer
        importer.replaceStepHook = { step in
            guard step == .assets else { return }
            // Damage the checkpoint so restoring it fails too.
            for name in (try? FileManager.default.contentsOfDirectory(atPath: checkpoints.path)) ?? [] {
                try? FileManager.default.removeItem(at: checkpoints.appendingPathComponent(name).appendingPathComponent("order.json"))
            }
            throw CocoaError(.fileWriteOutOfSpace)
        }
        do {
            _ = try importer.commitReplace(try stageIncoming(), into: original.id)
            Issue.record("expected a throw")
        } catch let error as ImportReplaceError {
            guard case .replaceFailed(_, let rollbackFailed, let checkpointID) = error else { Issue.record("\(error)"); return }
            #expect(rollbackFailed)
            let beforeImport = AgentSnapshotStore(store: fx.store, projectID: original.id).list().first { $0.meta.label == "Before import" }
            #expect(beforeImport?.id == checkpointID)
            #expect(error.localizedDescription.contains("Before import"))
        }
    }

    /// AgentKit gives a stored label back to the model after a restore, so it stays English on a translated device.
    @Test func theCheckpointLabelIsStoredInEnglishOnATranslatedDevice() throws {
        defer { fx.cleanUp() }
        try TextAudience.$userTransform.withValue({ "⟦\($0)⟧" }) {
            let result = try fx.importer.commitReplace(try stageIncoming(), into: original.id)
            let checkpoints = AgentSnapshotStore(store: fx.store, projectID: original.id).list()
            #expect(checkpoints.first { $0.id == result.checkpointID }?.meta.label == "Before import")
        }
    }

    /// The list and the restore that follows it show the name in the person's language; other labels stay as stored.
    @Test func checkpointTitlesTranslateTheReplaceLabels() throws {
        defer { fx.cleanUp() }
        let result = try fx.importer.commitReplace(try stageIncoming(), into: original.id)
        let snapshots = AgentSnapshotStore(store: fx.store, projectID: original.id)
        _ = try snapshots.restore(id: result.checkpointID)
        try snapshots.takeNext(kind: .manual, label: "My save")
        TextAudience.$userTransform.withValue({ "⟦\($0)⟧" }) {
            let titles = Set(snapshots.list().map(ProjectImporter.checkpointTitle))
            #expect(titles == ["⟦Before import⟧", "⟦Before restoring '⟦Before import⟧'⟧", "My save"])
        }
    }

    @Test func replaceWritesTheImportedAssetOrderAndUndoRestoresTheOldOne() throws {
        defer { fx.cleanUp() }
        let custom = ["old.json", "Sounds/click.json", "data.json"]
        try fx.store.setAssetOrder(original.id, custom)
        let tree = ImportFixture.shareSourceTree(name: "Incoming", assetOrder: ["Sounds/click.json", "data.json"])
        let result = try fx.importer.commitReplace(try fx.importer.stage(try fx.mapping(tree), from: tree), into: original.id)
        #expect(try fx.store.load(original.id).assetOrder == ["Sounds/click.json", "data.json"])
        _ = try AgentSnapshotStore(store: fx.store, projectID: original.id).restore(id: result.checkpointID)
        #expect(try fx.store.load(original.id).assetOrder == custom)
    }

    @Test func agentUndoAcrossAReplaceIsRefusedButLaterUndoWorks() throws {
        defer { fx.cleanUp() }
        let past = AgentSnapshotStore(store: fx.store, projectID: original.id, now: { Date().addingTimeInterval(-3600) })
        try past.takeNext(kind: .agent, label: "an old request")
        let result = try fx.importer.commitReplace(try stageIncoming(), into: original.id)
        let snapshots = AgentSnapshotStore(store: fx.store, projectID: original.id)
        #expect(throws: AgentSnapshotError.undoCrossesImport(beforeImportID: result.checkpointID)) { try snapshots.restoreLatest() }
        #expect(AgentSnapshotError.undoCrossesImport(beforeImportID: result.checkpointID).localizedDescription.contains("Before import"))
        #expect(try fx.store.load(original.id).fileOrder == ["App.swift", "View.swift"])

        let later = AgentSnapshotStore(store: fx.store, projectID: original.id, now: { Date().addingTimeInterval(3600) })
        try later.takeNext(kind: .agent, label: "a new request")
        _ = try fx.store.addFile(original.id, name: "New.swift")
        try snapshots.restoreLatest()
        #expect(try fx.store.load(original.id).fileOrder == ["App.swift", "View.swift"])
    }

    @Test func aStagedSourceThatIsNotUTF8FailsBeforeAnythingChanges() throws {
        defer { fx.cleanUp() }
        let staged = try stageIncoming()
        try Data([0xC3, 0x28]).write(to: staged.directory.appendingPathComponent("View.swift"))
        let checkpoints = AgentSnapshotStore(store: fx.store, projectID: original.id).list().map(\.id)
        #expect(throws: ImportError.unreadable("View.swift")) { try fx.importer.commitReplace(staged, into: original.id) }
        #expect(try fx.store.load(original.id) == original)
        #expect(AgentSnapshotStore(store: fx.store, projectID: original.id).list().map(\.id) == checkpoints)
    }

    private static func plist(_ name: String) -> Data {
        Data(#"<?xml version="1.0"?><plist version="1.0"><dict><key>Mine</key><string>\#(name)</string></dict></plist>"#.utf8)
    }

    private func rootFiles() throws -> [ProjectRootFile: Data] {
        try ProjectRootFile.allCases.reduce(into: [:]) { $0[$1] = try fx.store.readRootFile($1, in: original.id) }
    }

    /// The project's own three, and an import that brings three others.
    private func stagedRootFiles() throws -> (before: [ProjectRootFile: Data], staged: StagedImport) {
        let before: [ProjectRootFile: Data] = [.infoPlist: Self.plist("local"), .entitlements: Self.plist("local rights"),
                                               .appIcon: try TreeFixture.image(32, 32)]
        for (file, data) in before { try fx.store.writeRootFile(file, data, in: original.id) }
        var files = [ProjectRootFile.infoPlist: Self.plist("incoming"), .entitlements: Self.plist("incoming rights")]
        files[.appIcon] = try TreeFixture.image(64, 64)
        let tree = ImportFixture.shareSourceTree(name: "Incoming", rootFiles: files)
        return (before, try fx.importer.stage(try fx.mapping(tree), from: tree))
    }

    @Test func replaceSwapsThePlistAndEntitlementsAndKeepsTheIcon() throws {
        defer { fx.cleanUp() }
        let (before, staged) = try stagedRootFiles()
        let result = try fx.importer.commitReplace(staged, into: original.id)
        let after = try rootFiles()
        #expect(after == [.infoPlist: Self.plist("incoming"), .entitlements: Self.plist("incoming rights"), .appIcon: before[.appIcon]!])
        #expect(result.report.warnings.contains(.iconNotReplaced))
        _ = try AgentSnapshotStore(store: fx.store, projectID: original.id).restore(id: result.checkpointID)
        #expect(try rootFiles() == before)
    }

    /// A repo import says which files it was made from; a replace takes the plist and not the icon.
    @Test func theReportOfAReplaceListsThePlistItTookAndNotTheIcon() throws {
        defer { fx.cleanUp() }
        let tree = ImportTree.memory([
            "App.swift": Data("@main struct A {}".utf8),
            "MyApp/Info.plist": Data(#"<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>a</string><key>Mine</key><true/></dict></plist>"#.utf8),
            "AppIcon.png": try TreeFixture.image(64, 64),
        ])
        let result = try fx.importer.commitReplace(try fx.importer.stage(try fx.mapping(tree), from: tree), into: original.id)
        #expect(result.report.carried.map(\.file) == [.infoPlist])
        #expect(result.report.droppedKeys.map(\.key) == ["CFBundleIdentifier"])
        #expect(result.report.warnings.contains(.iconNotReplaced))
        #expect(try fx.store.readRootFile(.infoPlist, in: original.id) != nil)
        #expect(try fx.store.readRootFile(.appIcon, in: original.id) == nil)
    }

    @Test func replaceRemovesAPlistAndEntitlementsTheImportDoesNotHave() throws {
        defer { fx.cleanUp() }
        try fx.store.writeRootFile(.infoPlist, Self.plist("local"), in: original.id)
        try fx.store.writeRootFile(.entitlements, Self.plist("local rights"), in: original.id)
        let tree = ImportFixture.shareSourceTree(name: "Incoming")
        _ = try fx.importer.commitReplace(try fx.importer.stage(try fx.mapping(tree), from: tree), into: original.id)
        #expect(try rootFiles().isEmpty)
    }

    @Test func aFailureAfterTheRootFilesPutsTheOriginalsBack() throws {
        defer { fx.cleanUp() }
        let (before, staged) = try stagedRootFiles()
        var importer = fx.importer
        var swapped: [ProjectRootFile: Data] = [:]
        importer.replaceStepHook = { step in
            guard step == .settings else { return }
            swapped = try rootFiles()
            throw CocoaError(.fileWriteUnknown)
        }
        #expect(throws: ImportReplaceError.self) { try importer.commitReplace(staged, into: original.id) }
        #expect(swapped[.infoPlist] == Self.plist("incoming"))
        #expect(try rootFiles() == before)
    }

    @Test func aReplaceThatBringsTheSameIconHasNothingToSayAboutIt() throws {
        defer { fx.cleanUp() }
        let icon = try TreeFixture.image(64, 64)
        let tree = ImportTree.memory(["App.swift": Data("@main struct A {}".utf8), "AppIcon.png": icon])
        let staged = try fx.importer.stage(try fx.mapping(tree), from: tree)
        // The project already has exactly what this import would write.
        try fx.store.writeRootFile(.appIcon, try #require(staged.plan.rootFiles[.appIcon]), in: original.id)
        let result = try fx.importer.commitReplace(staged, into: original.id)
        #expect(!result.report.warnings.contains(.iconNotReplaced))
        #expect(result.report.carried.isEmpty)
    }

    private static let localTest = "import Testing // local"
    private static let incomingTest = "import Testing // incoming"

    private func tests() throws -> [String: String] {
        try fx.store.testFiles(of: original.id).reduce(into: [:]) { $0[$1] = try fx.store.read(path: $1, in: original.id) }
    }

    /// The project with a test of its own, and an import that brings another one or none.
    private func stagedWithTests(_ incomingHasTests: Bool) throws -> (before: [String: String], staged: StagedImport) {
        try fx.store.write(path: "Tests/LocalTests.swift", contents: Self.localTest, in: original.id)
        var files = ["App.swift": Data("@main struct A {}".utf8)]
        if incomingHasTests { files["Tests/IncomingTests.swift"] = Data(Self.incomingTest.utf8) }
        let tree = ImportTree.memory(files)
        return (try tests(), try fx.importer.stage(try fx.mapping(tree), from: tree))
    }

    @Test(arguments: [false, true]) func restoringBeforeImportBringsTheOriginalTestsBack(incomingHasTests: Bool) throws {
        defer { fx.cleanUp() }
        let (before, staged) = try stagedWithTests(incomingHasTests)
        let result = try fx.importer.commitReplace(staged, into: original.id)
        #expect(try tests() == (incomingHasTests ? ["Tests/IncomingTests.swift": Self.incomingTest] : [:]))
        _ = try AgentSnapshotStore(store: fx.store, projectID: original.id).restore(id: result.checkpointID)
        #expect(try tests() == before)
    }

    @Test(arguments: [false, true]) func aFailureAfterTheTestsSwapPutsTheOriginalTestsBack(incomingHasTests: Bool) throws {
        defer { fx.cleanUp() }
        let (before, staged) = try stagedWithTests(incomingHasTests)
        var importer = fx.importer
        var swapped: [String: String]?
        importer.replaceStepHook = { step in
            guard step == .packages else { return }
            swapped = try tests()
            throw CocoaError(.fileWriteUnknown)
        }
        #expect(throws: ImportReplaceError.self) { try importer.commitReplace(staged, into: original.id) }
        #expect(swapped != nil && swapped != before)
        #expect(try tests() == before)
    }

}
