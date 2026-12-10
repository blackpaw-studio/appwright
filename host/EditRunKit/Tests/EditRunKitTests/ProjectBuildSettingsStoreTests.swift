import Testing
import Foundation
@testable import EditRunKit

@Suite struct ProjectBuildSettingsStoreTests {
    private func makeStore() -> (ProjectStore, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BuildSettingsStoreTests-\(UUID().uuidString)")
        return (ProjectStore(root: root, makeUUID: { UUID() }, now: { Date(timeIntervalSince1970: 1_000) }), root)
    }

    private func manifestURL(_ root: URL, _ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString).appendingPathComponent("project.json")
    }

    @Test func settingsPersistAcrossLoad() throws {
        let (store, _) = makeStore()
        let project = try store.create(name: "Tuner")
        let settings = BuildSettings(swiftMode: .six, optimization: .release, customFlags: ["SHOW_X"])
        let saved = try store.setBuildSettings(project.id, settings)
        #expect(saved.build == settings)
        #expect(try store.load(project.id).build == settings)
    }

    @Test func otherFieldsArePreserved() throws {
        let (store, _) = makeStore()
        let created = try store.create(name: "Tuner")
        _ = try store.approveDomain("a.com", in: created.id)
        try store.setBuildSettings(created.id, BuildSettings(optimization: .release))
        let loaded = try store.load(created.id)
        #expect(loaded.allowedDomains == ["a.com"])
        #expect(loaded.name == created.name && loaded.fileOrder == created.fileOrder && loaded.icon == created.icon)
    }

    @Test func aManifestWithoutBuildLoadsAndIsRewrittenOnlyWhenASettingChanges() throws {
        let (store, root) = makeStore()
        let project = try store.create(name: "Old")
        // Strip `build` to look like a manifest from before this feature.
        let url = manifestURL(root, project.id)
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json.removeValue(forKey: "build")
        let legacy = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        try legacy.write(to: url)

        #expect(try store.load(project.id).build == .default)
        #expect(try Data(contentsOf: url) == legacy)

        try store.setBuildSettings(project.id, BuildSettings.default)
        #expect(try Data(contentsOf: url) == legacy)

        try store.setBuildSettings(project.id, BuildSettings(swiftMode: .six))
        #expect(try String(contentsOf: url, encoding: .utf8).contains("\"swiftMode\""))
    }

    @Test func changingSettingsNotifiesAndUnchangedSettingsDoNot() throws {
        final class Counter: @unchecked Sendable { var n = 0 }
        let counter = Counter()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BuildSettingsStoreTests-\(UUID().uuidString)")
        let store = ProjectStore(root: root, didChangeProjects: { counter.n += 1 })
        let project = try store.create(name: "Tuner")
        let before = counter.n
        try store.setBuildSettings(project.id, .default)
        #expect(counter.n == before)
        try store.setBuildSettings(project.id, BuildSettings(optimization: .release))
        #expect(counter.n == before + 1)
    }
}
