import AgentKit
import EditRunKit
import Foundation
import Observation

/// What the Info screen shows of the project's plists, read again after anything else may have written them. Every edit
/// goes through `ProjectEditorModel`, so it lands on the file as it is now and the open editor follows.
@MainActor @Observable
final class InfoEntitlementsModel {
    /// A file as the screen has it.
    enum Loaded<Document> {
        case ready(Document)
        /// It can't be read, so it can't be edited here either.
        case broken(Problem)
    }

    struct Problem {
        let message: String
        let line: Int?
        /// Its text shows in the editor. A binary plist or a file over the size limit has none to show.
        let isEditorText: Bool
        /// Where the editor should open the file; nil for the top.
        let diagnostic: Diagnostic?
    }

    private(set) var info: Loaded<InfoPlistDocument>
    private(set) var entitlements: Loaded<EntitlementsDocument>
    var saveError: String?

    private let editor: ProjectEditorModel

    init(editor: ProjectEditorModel) {
        self.editor = editor
        info = Self.load(from: editor)
        entitlements = Self.load(from: editor)
    }

    func hasFile(_ file: ProjectRootFile) -> Bool { editor.textRootFiles.contains(file) }

    func reload() {
        info = Self.load(from: editor)
        entitlements = Self.load(from: editor)
    }

    /// Returns whether the edit was saved; `saveError` says why not.
    @discardableResult
    func editInfo(_ change: (InfoPlistDocument) throws -> InfoPlistDocument) -> Bool {
        save { info = .ready(try editor.editDocument(change)) }
    }

    @discardableResult
    func editEntitlements(_ change: (EntitlementsDocument) throws -> EntitlementsDocument) -> Bool {
        save { entitlements = .ready(try editor.editDocument(change)) }
    }

    private func save(_ body: () throws -> Void) -> Bool {
        do { try body(); return true } catch {
            saveError = error.localizedDescription
            // The file may have stopped being readable since the screen last looked.
            reload()
            return false
        }
    }

    private static func load<Document: ProjectRootDocument>(from editor: ProjectEditorModel) -> Loaded<Document> {
        do { return .ready(try editor.document()) } catch {
            let diagnostic = (error as? any InfoPlistIssue)?.diagnostic(for: .user)
            let line = diagnostic.flatMap { $0.line > 0 ? $0.line : nil }
            return .broken(Problem(message: error.localizedDescription, line: line,
                                   isEditorText: editor.isEditorText(Document.file), diagnostic: diagnostic))
        }
    }
}
