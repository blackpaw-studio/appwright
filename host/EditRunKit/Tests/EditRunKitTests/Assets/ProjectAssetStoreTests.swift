import Testing
import Foundation
@testable import EditRunKit

func makeAssetStore() throws -> (ProjectStore, Project, ProjectAssetStore) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("AssetStoreTests-\(UUID().uuidString)")
    let store = ProjectStore(root: root)
    let project = try store.create(name: "A")
    return (store, project, store.assetStore(for: project.id))
}

@Suite struct ProjectAssetStoreTests {
    @Test func aManifestWithoutAssetOrderDecodesWithNoAssets() throws {
        let json = """
        {"id":"ABCDEF01-0000-0000-0000-000000000000","name":"Old","displayName":"Old","bundleID":"b","fileOrder":["App.swift"]}
        """
        let project = try JSONDecoder().decode(Project.self, from: Data(json.utf8))
        #expect(project.assetOrder == [])
    }

    @Test func assetOrderRoundTrips() throws {
        let project = Project(id: UUID(), name: "N", displayName: "N", bundleID: "b", fileOrder: [], assetOrder: ["b.png", "a.json"])
        let back = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        #expect(back.assetOrder == ["b.png", "a.json"])
    }

    @Test func writeThenListReturnsSizesAndKinds() throws {
        let (_, _, assets) = try makeAssetStore()
        try assets.write(name: "data.json", data: Data("{}".utf8))
        try assets.write(name: "photo.png", data: Data(count: 300))
        #expect(assets.list() == [ProjectAsset(name: "data.json", bytes: 2, kind: .text),
                                  ProjectAsset(name: "photo.png", bytes: 300, kind: .image)])
        #expect(assets.totalBytes() == 302)
    }

    @Test func writingTheSameNameReplacesTheContent() throws {
        let (_, _, assets) = try makeAssetStore()
        try assets.write(name: "a.txt", data: Data("one".utf8))
        try assets.write(name: "a.txt", data: Data("three".utf8))
        #expect(try assets.read(name: "a.txt", limit: 100) == Data("three".utf8))
        #expect(assets.list().count == 1)
    }

    @Test func readIsCappedAtTheLimit() throws {
        let (_, _, assets) = try makeAssetStore()
        try assets.write(name: "a.csv", data: Data(count: 100))
        #expect(try assets.read(name: "a.csv", limit: 10).count == 10)
    }

    @Test func deleteRemovesTheFileAndTheOrderEntry() throws {
        let (store, project, assets) = try makeAssetStore()
        try assets.write(name: "a.txt", data: Data("x".utf8))
        #expect(try store.load(project.id).assetOrder == ["a.txt"])
        try assets.delete(name: "a.txt")
        #expect(assets.list().isEmpty)
        #expect(try store.load(project.id).assetOrder == [])
    }

    @Test func aFileDroppedIntoAssetsOutOfBandAppearsAfterLoad() throws {
        let (store, project, assets) = try makeAssetStore()
        try assets.write(name: "a.txt", data: Data("x".utf8))
        let dir = store.directory(project.id).appendingPathComponent("Assets")
        try Data("y".utf8).write(to: dir.appendingPathComponent("b.txt"))
        #expect(try store.load(project.id).assetOrder == ["a.txt", "b.txt"])
    }

    @Test func aStaleLeftoverTempFileIsPurgedOnLoad() throws {
        let (store, project, assets) = try makeAssetStore()
        let temp = try assets.makeTempFile()
        try Data("partial".utf8).write(to: temp)
        let stale = Date().addingTimeInterval(-ProjectAssetStore.staleTempAge - 60)
        try FileManager.default.setAttributes([.modificationDate: stale], ofItemAtPath: temp.path)
        _ = try store.load(project.id)
        #expect(!FileManager.default.fileExists(atPath: temp.path))
    }

    @Test func commitMovesATempFileIntoAssetsReplacingAnExistingOne() throws {
        let (_, _, assets) = try makeAssetStore()
        try assets.write(name: "a.txt", data: Data("old".utf8))
        let temp = try assets.makeTempFile()
        try Data("new".utf8).write(to: temp)
        try assets.commit(temp: temp, as: "a.txt")
        #expect(try assets.read(name: "a.txt", limit: 10) == Data("new".utf8))
        #expect(!FileManager.default.fileExists(atPath: temp.path))
    }

    @Test func swiftListingIgnoresTheAssetsFolder() throws {
        let (store, project, assets) = try makeAssetStore()
        try assets.write(name: "a.txt", data: Data("x".utf8))
        #expect(try store.load(project.id).fileOrder == ["App.swift", "ContentView.swift"])
        let snapshot = FileManager.default.temporaryDirectory.appendingPathComponent("snap-\(UUID().uuidString)")
        #expect(try store.snapshotSources(of: project.id, to: snapshot).count == 2)
    }

    @Test func loadingAProjectKeepsAFreshTempFileButSweepsAStaleOne() throws {
        let clock = Date(timeIntervalSince1970: 2_000_000)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AssetStoreTests-\(UUID().uuidString)")
        let store = ProjectStore(root: root, now: { clock })
        let project = try store.create(name: "A")
        let assets = store.assetStore(for: project.id)
        let live = try assets.makeTempFile()
        let dead = try assets.makeTempFile()
        let aboutToExpire = try assets.makeTempFile()
        let age = ProjectAssetStore.staleTempAge
        for (file, secondsOld) in [(live, 5.0), (dead, age + 1), (aboutToExpire, age - 1)] {
            try FileManager.default.setAttributes([.modificationDate: clock.addingTimeInterval(-secondsOld)], ofItemAtPath: file.path)
        }
        _ = try store.load(project.id)
        #expect(FileManager.default.fileExists(atPath: live.path))
        #expect(FileManager.default.fileExists(atPath: aboutToExpire.path))
        #expect(!FileManager.default.fileExists(atPath: dead.path))
    }

    @Test func aDownloadInFlightSurvivesAProjectLoadAndCanStillCommit() throws {
        let (store, project, assets) = try makeAssetStore()
        let temp = try assets.makeTempFile()
        try Data("partial".utf8).write(to: temp)
        _ = try store.load(project.id)
        try assets.commit(temp: temp, as: "a.txt")
        #expect(try assets.read(name: "a.txt", limit: 10) == Data("partial".utf8))
    }
}
