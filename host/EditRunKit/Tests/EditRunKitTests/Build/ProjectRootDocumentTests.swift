import AgentKit
import Foundation
import Testing
@testable import EditRunKit

/// Edits on disk, where the editor, the agent and Undo write the same files.
@Suite struct ProjectRootDocumentTests {
    private struct Fixture {
        let store: ProjectStore
        let id: UUID
        func text(_ file: ProjectRootFile = .infoPlist) throws -> String? {
            try store.readRootFile(file, in: id).map { String(decoding: $0, as: UTF8.self) }
        }
        func write(_ text: String) throws { try store.writeRootFile(.infoPlist, Data(text.utf8), in: id) }
        func cleanUp() { try? FileManager.default.removeItem(at: store.root) }
    }

    private func makeFixture() throws -> Fixture {
        let store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("ProjectRootDocument-\(UUID().uuidString)"))
        return Fixture(store: store, id: try store.create(name: "Weather Card").id)
    }

    @Test func theFirstKeyCreatesTheFileAndTheLastOneTakesItAway() throws {
        let fx = try makeFixture()
        defer { fx.cleanUp() }
        #expect(try fx.store.readDocument(InfoPlistDocument.self, in: fx.id).values.isEmpty)
        #expect(fx.store.rootFiles(in: fx.id).isEmpty)

        _ = try fx.store.editDocument(InfoPlistDocument.self, in: fx.id) { try $0.settingMarketingVersion("2.0") }
        #expect(try fx.store.readDocument(InfoPlistDocument.self, in: fx.id).marketingVersion == "2.0")

        _ = try fx.store.editDocument(InfoPlistDocument.self, in: fx.id) { try $0.settingMarketingVersion("") }
        #expect(fx.store.rootFiles(in: fx.id).isEmpty)
    }

    /// The edit goes on top of what is there now, not on what a screen read earlier.
    @Test func anEditKeepsWhatSomethingElseWroteMeanwhile() throws {
        let fx = try makeFixture()
        defer { fx.cleanUp() }
        _ = try fx.store.readDocument(InfoPlistDocument.self, in: fx.id)
        try fx.write(plistXML("<dict><key>ExampleKey</key><string>agent</string></dict>"))
        let edited = try fx.store.editDocument(InfoPlistDocument.self, in: fx.id) { try $0.settingMarketingVersion("2.0") }
        #expect(edited.values["ExampleKey"] as? String == "agent")
        #expect(edited.marketingVersion == "2.0")
    }

    @Test func aFileThatDoesNotParseIsLeftAlone() throws {
        let fx = try makeFixture()
        defer { fx.cleanUp() }
        let broken = plistXML("<dict><key>ExampleKey</key></dict>")
        try fx.write(broken)
        #expect(throws: InfoPlistError.self) {
            try fx.store.editDocument(InfoPlistDocument.self, in: fx.id) { try $0.settingMarketingVersion("2.0") }
        }
        #expect(try fx.text() == broken)
    }

    /// Too long to hash safely, at the top or nested: both files count as broken, so the screen has nothing to edit.
    @Test(arguments: [false, true])
    func aFileWithAnUnusableKeyIsBrokenAndLeftAlone(isNested: Bool) throws {
        let fx = try makeFixture()
        defer { fx.cleanUp() }
        let entry = "<key>\(String(repeating: "k", count: UntrustedPlist.maxKeyLength + 1))</key><true/>"
        let text = plistXML("<dict>\(isNested ? "<key>Outer</key><dict>\(entry)</dict>" : entry)</dict>")
        for file in [ProjectRootFile.infoPlist, .entitlements] { try fx.store.writeRootFile(file, Data(text.utf8), in: fx.id) }

        #expect(throws: InfoPlistError.unusableKey) { try fx.store.readDocument(InfoPlistDocument.self, in: fx.id) }
        #expect(throws: InfoPlistError.unusableKey) {
            try fx.store.editDocument(InfoPlistDocument.self, in: fx.id) { try $0.settingMarketingVersion("2.0") }
        }
        #expect(throws: EntitlementsError.unusableKey) { try fx.store.readDocument(EntitlementsDocument.self, in: fx.id) }
        #expect(throws: EntitlementsError.unusableKey) {
            try fx.store.editDocument(EntitlementsDocument.self, in: fx.id) { $0.settingGameCenter(true) }
        }
        #expect(try fx.text(.infoPlist) == text)
        #expect(try fx.text(.entitlements) == text)
    }

    /// Saving loses comments and layout, so an edit that changes nothing doesn't save.
    @Test func anEditThatChangesNothingLeavesTheTextAlone() throws {
        let fx = try makeFixture()
        defer { fx.cleanUp() }
        let handWritten = plistXML("<dict> <!-- mine --> <key>CFBundleShortVersionString</key> <string>2.0</string> </dict>")
        try fx.write(handWritten)
        _ = try fx.store.editDocument(InfoPlistDocument.self, in: fx.id) { try $0.settingMarketingVersion("2.0") }
        #expect(try fx.text() == handWritten)
    }

    /// Saving it would make a file that every build refuses, the size limit here.
    @Test func anEditTheBuildWouldRefuseIsNotSaved() throws {
        let fx = try makeFixture()
        defer { fx.cleanUp() }
        #expect(throws: InfoPlistError.self) {
            try fx.store.editDocument(InfoPlistDocument.self, in: fx.id) {
                $0.settingUsage(String(repeating: "x", count: InfoPlistMerge.maxWrittenBytes), for: .camera)
            }
        }
        #expect(fx.store.rootFiles(in: fx.id).isEmpty)
    }

    @Test(arguments: [ProjectRootFile.infoPlist, .entitlements])
    func aFileOpenedInTheEditorStartsAsAnEmptyDictionaryAndIsNeverReplaced(file: ProjectRootFile) throws {
        let fx = try makeFixture()
        defer { fx.cleanUp() }
        try fx.store.createPlistIfMissing(file, in: fx.id)
        let data = try #require(try fx.store.readRootFile(file, in: fx.id))
        let isEmpty = try file == .infoPlist ? InfoPlistDocument(parsing: data).values.isEmpty : EntitlementsDocument(parsing: data).values.isEmpty
        #expect(isEmpty)

        try fx.store.writeRootFile(file, Data("half-typed".utf8), in: fx.id)
        try fx.store.createPlistIfMissing(file, in: fx.id)
        #expect(try fx.text(file) == "half-typed")
    }
}
