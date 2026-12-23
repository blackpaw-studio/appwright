import Testing
import Foundation
import AgentKit
@testable import EditRunKit

@Suite struct ProjectRootFileTests {
    private struct Fixture {
        let store: ProjectStore
        let project: Project
        var dir: URL { store.directory(project.id) }
        func url(_ file: ProjectRootFile) -> URL { dir.appendingPathComponent(file.rawValue) }
        func cleanUp() { try? FileManager.default.removeItem(at: store.root) }
    }

    private func makeFixture() throws -> Fixture {
        let store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("ProjectRootFile-\(UUID().uuidString)"))
        return Fixture(store: store, project: try store.create(name: "Weather Card"))
    }

    /// Bytes no text encoding would keep.
    private let binary = Data((0...255).map { UInt8($0) } + [0, 0xFF, 0xFE])

    @Test func theNamesAreTheOnesTheSpecPromises() {
        #expect(ProjectRootFile.allCases.map(\.rawValue) == ["Info.plist", "App.entitlements", "AppIcon.png"])
    }

    @Test(arguments: ProjectRootFile.allCases)
    func binaryDataRoundTripsAndAWriteReplacesTheWholeFile(file: ProjectRootFile) throws {
        let fx = try makeFixture()
        defer { fx.cleanUp() }
        try fx.store.writeRootFile(file, binary, in: fx.project.id)
        #expect(try fx.store.readRootFile(file, in: fx.project.id) == binary)

        try fx.store.writeRootFile(file, Data("short".utf8), in: fx.project.id)
        #expect(try fx.store.readRootFile(file, in: fx.project.id) == Data("short".utf8))
    }

    @Test func aMissingFileReadsAsNilAndDeletingItIsFine() throws {
        let fx = try makeFixture()
        defer { fx.cleanUp() }
        #expect(try fx.store.readRootFile(.infoPlist, in: fx.project.id) == nil)
        try fx.store.deleteRootFile(.infoPlist, in: fx.project.id)
        #expect(fx.store.rootFiles(in: fx.project.id).isEmpty)
    }

    /// Someone can clear the file in the editor: that is a file with nothing in it, not a missing or unreadable one.
    @Test func anEmptyFileReadsAsEmptyData() throws {
        let fx = try makeFixture()
        defer { fx.cleanUp() }
        try fx.store.writeRootFile(.entitlements, Data(), in: fx.project.id)
        #expect(try fx.store.readRootFile(.entitlements, in: fx.project.id) == Data())
        #expect(fx.store.rootFiles(in: fx.project.id) == [.entitlements])
    }

    @Test func anOversizedFileIsRefusedOnReadAndOnWrite() throws {
        let fx = try makeFixture()
        defer { fx.cleanUp() }
        let limit = ProjectRootFile.entitlements.maxBytes
        let atLimit = Data(count: limit), over = Data(count: limit + 1)
        try fx.store.writeRootFile(.entitlements, atLimit, in: fx.project.id)

        #expect(throws: ProjectRootFileError.tooLarge(.entitlements)) {
            try fx.store.writeRootFile(.entitlements, over, in: fx.project.id)
        }
        #expect(try fx.store.readRootFile(.entitlements, in: fx.project.id) == atLimit, "a refused write leaves the old file")

        try over.write(to: fx.url(.entitlements))
        #expect(throws: ProjectRootFileError.tooLarge(.entitlements)) {
            try fx.store.readRootFile(.entitlements, in: fx.project.id)
        }
    }

    @Test func aLinkIsNeverReadWrittenThroughOrDeleted() throws {
        let fx = try makeFixture()
        defer { fx.cleanUp() }
        let outside = fx.store.root.appendingPathComponent("outside")
        try Data("secret".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: fx.url(.entitlements), withDestinationURL: outside)
        try FileManager.default.linkItem(at: outside, to: fx.url(.infoPlist))

        for file in [ProjectRootFile.entitlements, .infoPlist] {
            #expect(throws: ProjectRootFileError.link(file)) { try fx.store.readRootFile(file, in: fx.project.id) }
            #expect(throws: ProjectRootFileError.link(file)) { try fx.store.writeRootFile(file, Data("x".utf8), in: fx.project.id) }
            #expect(throws: ProjectRootFileError.link(file)) { try fx.store.deleteRootFile(file, in: fx.project.id) }
        }
        #expect(fx.store.rootFiles(in: fx.project.id).isEmpty)
        #expect(try Data(contentsOf: outside) == Data("secret".utf8))
    }

    @Test func aFolderOrPipeWithTheNameIsRefusedWithoutHanging() throws {
        let fx = try makeFixture()
        defer { fx.cleanUp() }
        try FileManager.default.createDirectory(at: fx.url(.infoPlist), withIntermediateDirectories: false)
        #expect(mkfifo(fx.url(.appIcon).path, 0o644) == 0)
        for file in [ProjectRootFile.infoPlist, .appIcon] {
            #expect(throws: ProjectRootFileError.notPlainFile(file)) { try fx.store.readRootFile(file, in: fx.project.id) }
            #expect(throws: ProjectRootFileError.notPlainFile(file)) { try fx.store.writeRootFile(file, Data("x".utf8), in: fx.project.id) }
            #expect(throws: ProjectRootFileError.notPlainFile(file)) { try fx.store.deleteRootFile(file, in: fx.project.id) }
        }
    }

    @Test func deletingRemovesOnlyThatFile() throws {
        let fx = try makeFixture()
        defer { fx.cleanUp() }
        for file in ProjectRootFile.allCases { try fx.store.writeRootFile(file, binary, in: fx.project.id) }
        #expect(fx.store.rootFiles(in: fx.project.id) == ProjectRootFile.allCases)
        try fx.store.deleteRootFile(.entitlements, in: fx.project.id)
        #expect(fx.store.rootFiles(in: fx.project.id) == [.infoPlist, .appIcon])
        #expect(try fx.store.readRootFile(.entitlements, in: fx.project.id) == nil)
    }

    @Test func theProjectsSwiftFilesAndFolderAreOtherwiseUnaffected() throws {
        let fx = try makeFixture()
        defer { fx.cleanUp() }
        let before = try FileManager.default.contentsOfDirectory(atPath: fx.dir.path)
        for file in ProjectRootFile.allCases { try fx.store.writeRootFile(file, binary, in: fx.project.id) }
        #expect(throws: ProjectRootFileError.self) {
            try fx.store.writeRootFile(.entitlements, Data(count: ProjectRootFile.entitlements.maxBytes + 1), in: fx.project.id)
        }
        #expect(try fx.store.load(fx.project.id).fileOrder == fx.project.fileOrder)
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: fx.dir.path))
                == Set(before + ProjectRootFile.allCases.map(\.rawValue)), "no temporary file is left behind")
    }
}
