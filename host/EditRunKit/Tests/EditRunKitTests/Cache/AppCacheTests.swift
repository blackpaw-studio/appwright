import Foundation
import Testing
@testable import EditRunKit

@Suite struct AppCacheTests {
    static let listed = ["Build", "ModuleCache-ios-27.2", "ModuleCache-sim-27.2", "Packages", "PackageBuilds-ios", "WebPages", "AppleDocs"]
    static let unlisted = ["Exports", "ModelLists", "Builds", "ModuleCache", "PackageBuilds", "WebPages2", "com.example.other"]

    @Test(arguments: listed) func removesAListedFolder(name: String) throws {
        let fixture = try CacheFixture()
        try fixture.file("\(name)/a/b/file")
        _ = fixture.cache().clear()
        #expect(!fixture.exists("\(name)/a/b/file"))
    }

    @Test(arguments: unlisted) func keepsAnUnlistedName(name: String) throws {
        let fixture = try CacheFixture()
        try fixture.file("\(name)/file")
        #expect(fixture.cache().size() == 0)
        #expect(fixture.cache().clear() == CacheClearResult(freed: 0, isComplete: true))
        #expect(fixture.exists("\(name)/file"))
    }

    @Test func sizeAndFreedCountTheListedFoldersOnly() throws {
        let fixture = try CacheFixture()
        try fixture.file("Build/one", bytes: 100)
        try fixture.file("AppleDocs/two", bytes: 20)
        try fixture.file("Exports/kept", bytes: 5000)
        #expect(fixture.cache().size() == 120)
        #expect(fixture.cache().clear() == CacheClearResult(freed: 120, isComplete: true))
        #expect(fixture.cache().size() == 0)
    }

    @Test func aMissingCachesFolderIsEmpty() throws {
        let fixture = try CacheFixture()
        try FileManager.default.removeItem(at: fixture.caches)
        #expect(fixture.cache().size() == 0)
        #expect(fixture.cache().clear() == CacheClearResult(freed: 0, isComplete: true))
    }

    @Test func aListedSymlinkIsNeitherSizedNorFollowed() throws {
        let fixture = try CacheFixture()
        try fixture.file("Outside/precious", bytes: 100, in: fixture.root)
        try FileManager.default.createSymbolicLink(at: fixture.caches.appendingPathComponent("Build"),
                                                   withDestinationURL: fixture.root.appendingPathComponent("Outside"))
        #expect(fixture.cache().size() == 0)
        #expect(fixture.cache().clear().freed == 0)
        #expect(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("Outside/precious").path))
    }

    @Test(arguments: ["Build", "Packages/owner/repo"]) func aSymlinkInsideAFolderIsNotFollowed(folder: String) throws {
        let fixture = try CacheFixture()
        try fixture.file("Outside/precious", bytes: 100, in: fixture.root)
        try fixture.file("\(folder)/own", bytes: 7)
        try FileManager.default.createSymbolicLink(at: fixture.caches.appendingPathComponent("\(folder)/link"),
                                                   withDestinationURL: fixture.root.appendingPathComponent("Outside"))
        #expect(fixture.cache().size() == 7)
        #expect(fixture.cache().clear().freed == 7)
        #expect(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("Outside/precious").path))
    }

    @Test func aPartialFailureIsReportedAndOnlyWhatWentIsCounted() throws {
        let fixture = try CacheFixture()
        try fixture.file("Build/gone", bytes: 30)
        try fixture.file("Build/stuck", bytes: 500)
        try fixture.file("WebPages/page", bytes: 4)
        #expect(fixture.cache(files: StuckCacheFiles()).clear() == CacheClearResult(freed: 34, isComplete: false))
        #expect(fixture.exists("Build/stuck"))
    }

    // Package downloads don't take the build lock: the store's scratch files must survive a clear.
    static let scratch = ["Packages/.tmp/archive.tar.gz", "Packages/owner/repo/.1.0.0.tmp-ABC/Sources/a.swift"]

    @Test(arguments: scratch) func leavesADownloadInProgressAlone(path: String) throws {
        let fixture = try CacheFixture()
        try fixture.file("Packages/owner/repo/0.9.0/.complete", bytes: 3)
        try fixture.file(path, bytes: 50)
        let cache = fixture.cache(launchedAt: .distantPast)
        #expect(cache.size() == 3)
        #expect(cache.clear() == CacheClearResult(freed: 3, isComplete: true))
        #expect(fixture.exists(path))
        #expect(!fixture.exists("Packages/owner/repo/0.9.0"))
    }

    @Test(arguments: scratch) func removesScratchLeftByAnEarlierLaunch(path: String) throws {
        let fixture = try CacheFixture()
        try fixture.file(path, bytes: 50)
        let cache = fixture.cache(launchedAt: .distantFuture)
        #expect(cache.clear() == CacheClearResult(freed: 50, isComplete: true))
        #expect(!fixture.exists(path))
    }

    /// A package's own hidden files are not the store's scratch.
    @Test func removesHiddenFilesThatBelongToAPackage() throws {
        let fixture = try CacheFixture()
        try fixture.file("Packages/owner/repo/1.0.0/.gitignore", bytes: 9)
        #expect(fixture.cache().clear().freed == 9)
        #expect(!fixture.exists("Packages/owner"))
    }

    static let release = "Packages/owner/repo/1.0.0"

    /// As if the app were killed after the first removal inside the release.
    @Test func aReleaseLosesItsMarkerBeforeAnythingElse() throws {
        let fixture = try CacheFixture()
        try fixture.file("\(Self.release)/.complete", bytes: 3)
        try fixture.file("\(Self.release)/Sources/a.swift", bytes: 5)
        let result = fixture.cache(files: RefusingCacheFiles(refused: "1.0.0")).clear()
        #expect(result == CacheClearResult(freed: 3, isComplete: false))
        #expect(!fixture.exists("\(Self.release)/.complete"))
        #expect(fixture.exists("\(Self.release)/Sources/a.swift"))
    }

    @Test func aReleaseWhoseMarkerStaysIsLeftAlone() throws {
        let fixture = try CacheFixture()
        try fixture.file("\(Self.release)/.complete", bytes: 3)
        try fixture.file("\(Self.release)/Sources/a.swift", bytes: 5)
        try fixture.file("Build/other", bytes: 7)
        let result = fixture.cache(files: RefusingCacheFiles(refused: ".complete")).clear()
        #expect(result == CacheClearResult(freed: 7, isComplete: false))
        #expect(fixture.exists("\(Self.release)/Sources/a.swift"))
        #expect(fixture.exists("\(Self.release)/.complete"))
    }

    @Test func theMarkerIsNotLookedForThroughALink() throws {
        let fixture = try CacheFixture()
        try fixture.file("Outside/.complete", bytes: 3, in: fixture.root)
        try FileManager.default.createDirectory(at: fixture.caches, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: fixture.caches.appendingPathComponent("Build"),
                                                   withDestinationURL: fixture.root.appendingPathComponent("Outside"))
        try FileManager.default.createDirectory(at: fixture.caches.appendingPathComponent("Packages/owner/repo"),
                                                withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: fixture.caches.appendingPathComponent(Self.release),
                                                   withDestinationURL: fixture.root.appendingPathComponent("Outside"))
        #expect(fixture.cache().clear().isComplete)
        #expect(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("Outside/.complete").path))
    }

    /// `PackageBuildRunner` reuses a module on its marker alone.
    @Test func eachPackageModuleLosesItsMarkerBeforeAnythingElse() throws {
        let fixture = try CacheFixture()
        try fixture.file("PackageBuilds-ios/stuck/.complete", bytes: 3)
        try fixture.file("PackageBuilds-ios/stuck/A.o", bytes: 5)
        try fixture.file("PackageBuilds-ios/other/.complete", bytes: 2)
        try fixture.file("PackageBuilds-ios/other/B.o", bytes: 4)
        let result = fixture.cache(files: RefusingCacheFiles(refused: "stuck")).clear()
        #expect(result == CacheClearResult(freed: 9, isComplete: false))
        #expect(!fixture.exists("PackageBuilds-ios/stuck/.complete"))
        #expect(fixture.exists("PackageBuilds-ios/stuck/A.o"))
        #expect(!fixture.exists("PackageBuilds-ios/other"))
    }

    @Test func anEmptiedPackageBuildsFolderGoesToo() throws {
        let fixture = try CacheFixture()
        try fixture.file("PackageBuilds-sim/key/.complete")
        _ = fixture.cache().clear()
        #expect(!fixture.exists("PackageBuilds-sim"))
    }
}
