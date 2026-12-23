import CoreGraphics
import Foundation
import Testing
@testable import EditRunKit

@MainActor @Suite struct ProjectIconLoaderTests {
    /// Counts what is decoded, so a test can tell a cached image from a new one.
    private final class Decodes: @unchecked Sendable {
        private let lock = NSLock()
        private var folders: [URL] = []
        var count: Int { lock.withLock { folders.count } }
        func record(_ folder: URL) { lock.withLock { folders.append(folder) } }
    }

    private struct Fixture {
        let id = UUID()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ProjectIcon-\(UUID().uuidString)")
        let decodes = Decodes()
        let loader: ProjectIconLoader
        var folder: URL { root.appendingPathComponent(id.uuidString) }

        @MainActor init() throws {
            let (root, decodes) = (root, decodes)
            loader = ProjectIconLoader(directory: { root.appendingPathComponent($0.uuidString) }) { folder in
                decodes.record(folder)
                return ProjectAppIcon.load(in: folder).scaled(pixels: 32)
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        func write(_ data: Data) throws { try ProjectRootFile.appIcon.write(data, in: folder) }
        func cleanUp() { try? FileManager.default.removeItem(at: root) }

        @MainActor func refreshed() async -> ProjectIconLoader.Artwork {
            loader.refresh(id)
            await loader.settle()
            return loader.artwork(for: id)
        }
    }

    private func color(_ artwork: ProjectIconLoader.Artwork) -> IconFixtures.RGB? {
        guard case .image(let image) = artwork else { return nil }
        return IconFixtures.color(in: image, x: 0.5, y: 0.5)
    }

    private let red = IconFixtures.stripes([.red], width: 64, height: 64)
    private let blue = IconFixtures.stripes([.blue], width: 65, height: 65)

    @Test func aProjectWithoutAnImageShowsItsSymbolAndDecodesNothing() async throws {
        let fx = try Fixture()
        defer { fx.cleanUp() }
        #expect(fx.loader.artwork(for: fx.id) == .symbol)
        #expect(await fx.refreshed() == .symbol)
        #expect(fx.decodes.count == 0)
    }

    @Test func anImageIsDecodedOnceUntilTheFileChanges() async throws {
        let fx = try Fixture()
        defer { fx.cleanUp() }
        try fx.write(red)
        fx.loader.refresh(fx.id)
        #expect(fx.loader.artwork(for: fx.id) == .loading)
        fx.loader.refresh(fx.id)
        #expect(color(await fx.refreshed())?.isClose(to: .red) == true)
        #expect(color(await fx.refreshed()) != nil)
        #expect(fx.decodes.count == 1)

        try fx.write(blue)
        fx.loader.refresh(fx.id)
        #expect(color(fx.loader.artwork(for: fx.id))?.isClose(to: .red) == true, "the old image stays up until the new one is ready")
        await fx.loader.settle()
        #expect(color(fx.loader.artwork(for: fx.id))?.isClose(to: .blue) == true)
        #expect(fx.decodes.count == 2)
    }

    @Test func removingTheFileBringsTheSymbolBack() async throws {
        let fx = try Fixture()
        defer { fx.cleanUp() }
        try fx.write(red)
        #expect(color(await fx.refreshed()) != nil)
        try ProjectRootFile.appIcon.delete(in: fx.folder)
        #expect(await fx.refreshed() == .symbol)
    }

    @Test func aFileRemovedWhileItIsBeingDecodedDoesNotComeBack() async throws {
        let fx = try Fixture()
        defer { fx.cleanUp() }
        try fx.write(red)
        fx.loader.refresh(fx.id)
        try ProjectRootFile.appIcon.delete(in: fx.folder)
        #expect(await fx.refreshed() == .symbol)
    }

    @Test func aBadFileShowsTheSymbolAndIsNotDecodedAgain() async throws {
        let fx = try Fixture()
        defer { fx.cleanUp() }
        try fx.write(Data("nonsense".utf8))
        #expect(await fx.refreshed() == .symbol)
        #expect(await fx.refreshed() == .symbol)
        #expect(fx.decodes.count == 1)
    }

    @Test func anIconOverTheStoredLimitShowsTheSymbolAndOneAtTheLimitLoads() async throws {
        let fx = try Fixture()
        defer { fx.cleanUp() }
        let side = AppIconImage.Limit.stored.maxDimension
        try fx.write(IconFixtures.blackPNG(width: side + 1, height: side + 1))
        #expect(await fx.refreshed() == .symbol)
        #expect(ProjectAppIcon.load(in: fx.folder).buildWarning?.contains("too large") == true)

        try fx.write(IconFixtures.blackPNG(width: side, height: side))
        #expect(color(await fx.refreshed()) != nil)
    }

    // MARK: ProjectAppIcon

    @Test func loadTellsAMissingImageFromAUsableAndABadOne() throws {
        let fx = try Fixture()
        defer { fx.cleanUp() }
        #expect(ProjectAppIcon.load(in: fx.folder).image == nil)
        #expect(ProjectAppIcon.load(in: fx.folder).buildWarning == nil)

        try fx.write(red)
        #expect(ProjectAppIcon.load(in: fx.folder).image != nil)
        #expect(ProjectAppIcon.load(in: fx.folder).buildWarning == nil)

        try fx.write(IconFixtures.stripes([.red], width: 200, height: 100))
        #expect(ProjectAppIcon.load(in: fx.folder).image == nil)
        let warning = try #require(ProjectAppIcon.load(in: fx.folder).buildWarning)
        #expect(warning.contains("AppIcon.png") && warning.contains("200 × 100"))
    }

    @Test func aLinkNamedLikeTheIconIsABadFile() throws {
        let fx = try Fixture()
        defer { fx.cleanUp() }
        let outside = fx.root.appendingPathComponent("outside.png")
        try red.write(to: outside)
        try FileManager.default.createSymbolicLink(at: fx.folder.appendingPathComponent("AppIcon.png"), withDestinationURL: outside)
        #expect(ProjectAppIcon.load(in: fx.folder).image == nil)
        #expect(ProjectAppIcon.load(in: fx.folder).buildWarning != nil)
    }
}
