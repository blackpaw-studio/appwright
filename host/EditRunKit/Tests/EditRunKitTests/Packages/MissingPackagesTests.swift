import AgentKit
import Foundation
import Testing
@testable import EditRunKit

@Suite struct MissingPackagesTests {
    static let commit = String(repeating: "a", count: 40)
    static let other = String(repeating: "b", count: 40)

    /// Serves one small archive, built from `commit`, and remembers what was asked for.
    private final class Source: PackageSource, @unchecked Sendable {
        private let lock = NSLock()
        private var asked: [String] = []
        var downloads: [String] { lock.withLock { asked } }

        func tags(of identity: PackageIdentity) async throws -> [PackageTag] { [] }

        func archive(of identity: PackageIdentity, tag: PackageTag, to file: URL) async throws {
            lock.withLock { asked.append(identity.repo) }
            var tar = TarBuilder()
            tar.addPax(["comment": MissingPackagesTests.commit], global: true)
            tar.add("repo-1.0.0/Package.swift", "// swift-tools-version: 5.9")
            try Data(GzipBuilder.tarGz(tar.finished())).write(to: file)
        }
    }

    private let project: URL
    private let store: PackageSourceStore
    private let source = Source()
    private var setup: PackageSetup { PackageSetup(source: source, store: store) }

    init() throws {
        let scratch = try makeScratchDirectory()
        project = scratch.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        store = PackageSourceStore(root: scratch.appendingPathComponent("Packages"))
    }

    private func pin(_ repo: String, commit: String? = MissingPackagesTests.commit) -> PackagesResolved.Pin {
        PackagesResolved.Pin(url: "https://github.com/owner/\(repo)", tag: "1.0.0", commit: commit)
    }

    private func save(_ pins: [PackagesResolved.Pin]) throws {
        try PackagesResolved(requirements: [.init(url: pins[0].url, version: "1.0.0")], pins: pins).save(to: project)
    }

    private func cache(_ repo: String, commit: String) throws -> URL {
        let directory = store.root.appendingPathComponent("owner/\(repo)/1.0.0")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(#"{"commit":"\#(commit)"}"#.utf8).write(to: directory.appendingPathComponent(".complete"))
        return directory
    }

    @Test func nothingToFetchWithoutPins() {
        #expect(MissingPackages(projectDirectory: project, store: store) == nil)
    }

    /// Another project may have pinned the same tag at another commit: its copy builds, and stays.
    @Test func aCachedReleaseIsNotFetchedAgainWhateverItsCommit() throws {
        let directory = try cache("kept", commit: Self.other)
        try save([pin("kept")])
        #expect(MissingPackages(projectDirectory: project, store: store) == nil)
        #expect(FileManager.default.fileExists(atPath: directory.path))
    }

    @Test func fetchesOnlyWhatIsMissing() async throws {
        let kept = try cache("kept", commit: Self.other)
        try save([pin("kept"), pin("gone")])
        let missing = try #require(MissingPackages(projectDirectory: project, store: store))
        try await missing.fetch(setup)
        #expect(source.downloads == ["gone"])
        #expect(FileManager.default.fileExists(atPath: kept.appendingPathComponent(".complete").path))
        #expect(MissingPackages(projectDirectory: project, store: store) == nil)
    }

    @Test func aDownloadThatIsNotThePinnedCommitFails() async throws {
        try save([pin("gone", commit: Self.other)])
        let missing = try #require(MissingPackages(projectDirectory: project, store: store))
        await #expect(throws: PackagePinsError.gone) { try await missing.fetch(setup) }
    }

    /// A hand-edited list fetches nothing; the build says what is wrong with it.
    @Test func anUnreadablePinFetchesNothing() throws {
        try save([pin("gone"), PackagesResolved.Pin(url: "https://example.com/x/y", tag: "1.0.0", commit: nil)])
        #expect(MissingPackages(projectDirectory: project, store: store) == nil)
    }
}
