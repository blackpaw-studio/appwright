import Testing
import Foundation
@testable import EditRunKit

@Suite struct GuestBundleAssemblerTests {
    private func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AssemblerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeInputs(in dir: URL, assets: [String: Data]) throws -> (exe: URL, assets: [URL]) {
        let exe = dir.appendingPathComponent("out")
        try Data("EXE".utf8).write(to: exe)
        let urls = try assets.keys.sorted().map { name -> URL in
            let url = dir.appendingPathComponent("src-\(name)")
            try assets[name]!.write(to: url)
            // The packaged name is the asset's, not the scratch file's.
            let named = dir.appendingPathComponent("Assets", isDirectory: true)
            try FileManager.default.createDirectory(at: named, withIntermediateDirectories: true)
            let target = named.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }
        return (exe, urls)
    }

    @Test func assetsLandAtTheRootOfTheAppWithIdenticalBytes() throws {
        let dir = try scratch()
        let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        let inputs = try makeInputs(in: dir, assets: ["data.json": Data("{}".utf8), "tiny.png": png])
        let app = dir.appendingPathComponent("Guest.app")
        let packaged = try GuestBundleAssembler.assemble(executable: inputs.exe, executableName: "Guest", infoPlist: Data("PLIST".utf8),
                                                         assets: inputs.assets, into: app)
        #expect(try Data(contentsOf: app.appendingPathComponent("tiny.png")) == png)
        #expect(try Data(contentsOf: app.appendingPathComponent("data.json")) == Data("{}".utf8))
        #expect(packaged == PackagedAssets(names: ["data.json", "tiny.png"], totalBytes: 2 + png.count))
        #expect(try Data(contentsOf: app.appendingPathComponent("Guest")) == Data("EXE".utf8))
    }

    @Test func noAssetsGivesTheBundleThePlainShape() throws {
        let dir = try scratch()
        let inputs = try makeInputs(in: dir, assets: [:])
        let app = dir.appendingPathComponent("Guest.app")
        let packaged = try GuestBundleAssembler.assemble(executable: inputs.exe, executableName: "Guest", infoPlist: Data("PLIST".utf8),
                                                         assets: [], into: app)
        #expect(packaged == PackagedAssets(names: [], totalBytes: 0))
        #expect(try FileManager.default.contentsOfDirectory(atPath: app.path).sorted() == ["Guest", "Info.plist"])
        let attributes = try FileManager.default.attributesOfItem(atPath: app.appendingPathComponent("Guest").path)
        #expect((attributes[.posixPermissions] as? Int) == 0o755)
    }

    @Test func aStaleBundleIsReplacedNotMerged() throws {
        let dir = try scratch()
        let inputs = try makeInputs(in: dir, assets: ["old.txt": Data("x".utf8)])
        let app = dir.appendingPathComponent("Guest.app")
        _ = try GuestBundleAssembler.assemble(executable: inputs.exe, executableName: "Guest", infoPlist: Data(), assets: inputs.assets, into: app)
        _ = try GuestBundleAssembler.assemble(executable: inputs.exe, executableName: "Guest", infoPlist: Data(), assets: [], into: app)
        #expect(!FileManager.default.fileExists(atPath: app.appendingPathComponent("old.txt").path))
    }

    @Test func anAssetCannotReplaceTheExecutableOrInfoPlist() throws {
        let dir = try scratch()
        for clash in ["Guest", "Info.plist", "_CodeSignature"] {
            let inputs = try makeInputs(in: dir, assets: [clash: Data("x".utf8)])
            #expect(throws: GuestBundleAssembler.Failure.self) {
                try GuestBundleAssembler.assemble(executable: inputs.exe, executableName: "Guest", infoPlist: Data(),
                                                  assets: inputs.assets, into: dir.appendingPathComponent("G.app"))
            }
        }
    }
}
