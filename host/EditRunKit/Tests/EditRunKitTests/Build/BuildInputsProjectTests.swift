import Testing
import Foundation
@testable import EditRunKit

@Suite struct BuildInputsProjectTests {
    private func makeStore() -> ProjectStore {
        ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("BuildInputsProject-\(UUID().uuidString)"))
    }
    private func digest(_ store: ProjectStore, _ project: Project, sources: [URL]? = nil) throws -> String {
        try InputsDigest.compute(store.buildInputs(for: store.load(project.id), sources: sources))
    }
    private func writeAsset(_ store: ProjectStore, _ project: Project, _ name: String, _ text: String) throws {
        try store.assetStore(for: project.id).write(name: name, data: Data(text.utf8))
    }

    @Test func aSnapshotOfAnUnchangedProjectMatchesTheLiveRead() throws {
        let store = makeStore()
        let project = try store.create(name: "App")
        let snapshotDir = FileManager.default.temporaryDirectory.appendingPathComponent("snap-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: snapshotDir) }
        let urls = try store.snapshotSources(of: project.id, to: snapshotDir)
        #expect(try digest(store, project, sources: urls) == digest(store, project))
    }

    @Test func editingASourceAnAssetOrAStringCatalogChangesTheDigest() throws {
        let store = makeStore()
        let project = try store.create(name: "App")
        let base = try digest(store, project)

        try store.write(file: project.fileOrder[0], contents: "// changed\n", in: project.id)
        let afterSource = try digest(store, project)
        #expect(afterSource != base)

        try writeAsset(store, project, "icons/logo.png", "v1")
        let afterAsset = try digest(store, project)
        #expect(afterAsset != afterSource)
        try writeAsset(store, project, "icons/logo.png", "v2")
        let afterNested = try digest(store, project)
        #expect(afterNested != afterAsset)

        try writeAsset(store, project, "Localizable.xcstrings", #"{"strings":{}}"#)
        let afterCatalog = try digest(store, project)
        #expect(afterCatalog != afterNested)
        try writeAsset(store, project, "Localizable.xcstrings", #"{"strings":{"a":{}}}"#)
        #expect(try digest(store, project) != afterCatalog)
    }

    @Test func testsTheNameAndTheIconAreNotBuildInputs() throws {
        let store = makeStore()
        let project = try store.create(name: "App")
        let base = try digest(store, project)
        try store.write(path: "Tests/AppTests.swift", contents: "import Testing\n", in: project.id)
        _ = try store.rename(project.id, to: "Renamed")
        _ = try store.setIcon(project.id, AppIcon(symbol: "star.fill", tint: .allCases[0]))
        #expect(try digest(store, project) == base)
    }

    @Test func buildSettingsAndPackagePinsAreInputs() throws {
        let store = makeStore()
        let project = try store.create(name: "App")
        let base = try digest(store, project)
        var settings = BuildSettings.default
        settings.optimization = .release
        _ = try store.setBuildSettings(project.id, settings)
        let afterSettings = try digest(store, project)
        #expect(afterSettings != base)

        let resolved = PackagesResolved(requirements: [.init(url: "u", version: "from: 1.0.0")],
                                        pins: [.init(url: "u", tag: "1.0.0", commit: "c")])
        try resolved.save(to: store.directory(project.id))
        #expect(try digest(store, project) != afterSettings)
    }
}
