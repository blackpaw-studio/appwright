import AgentKit
import AgentKitUI
import EditRunKit
import Foundation
import Observation

/// A diagnostic highlight painted into one file's editor until the next build.
struct EditorHighlight: Identifiable, Equatable {
    let id: String
    let range: NSRange
    let severity: Diagnostic.Severity
}

/// One-shot request for the editor to scroll to a line and select a range.
struct EditorJump: Equatable {
    let id = UUID()
    let file: String
    let lineIndex: Int  // 0-based, as Runestone's goToLine expects
    let range: NSRange
}

/// State and actions behind the project screen: open file, autosave, build, diagnostics.
@MainActor
@Observable
final class ProjectEditorModel: AgentEditorHooks {
    static let autosaveDelay: Duration = .milliseconds(600)

    private(set) var project: Project
    private(set) var selectedFile: String?
    private(set) var texts: [String: String] = [:]
    private(set) var phase: BuildPhase?
    private(set) var isBuilding = false
    private(set) var lastReport: BuildReport?
    /// Set when Run found the project's iOS SDK missing; the screen offers the download until this is cleared.
    var missingSDK: MissingSDKRequest?
    private(set) var highlights: [String: [EditorHighlight]] = [:]
    private(set) var jump: EditorJump?
    /// The project's non-Swift files, newest list as of the last `refreshAssets()`.
    private(set) var assets: [ProjectAsset] = []
    /// The asset folders, empty ones included, as of the last `refreshAssets()`.
    private(set) var assetFolders: [String] = []
    /// The project's own plists (`Info.plist`, `App.entitlements`) that exist. They open as plain text beside the Swift files.
    private(set) var textRootFiles: [ProjectRootFile] = []
    /// Files the user showed the agent in chat; never bundled into the app.
    private(set) var attachments: [AttachmentRef] = []
    var errorMessage: String?
    /// Goes up with every change to what a build reads: files, assets, packages and build settings. The preview follows it.
    private(set) var sourceRevision = 0

    private var dirty: Set<String> = []
    private var autosaveTask: Task<Void, Never>?
    private let store: ProjectStore
    private let builder: any ProjectBuilding
    private let session: BuildSession
    private let autosaveDelay: Duration
    private let now: () -> Date

    init(project: Project, store: ProjectStore, builder: any ProjectBuilding, session: BuildSession,
         autosaveDelay: Duration = ProjectEditorModel.autosaveDelay, now: @escaping () -> Date = Date.init) {
        self.project = project
        self.store = store
        self.builder = builder
        self.session = session
        self.autosaveDelay = autosaveDelay
        self.now = now
        let preferred = project.fileOrder.first { $0 == "ContentView.swift" } ?? project.fileOrder.first
        if let preferred { select(preferred) }
        refreshAssets()
    }

    // MARK: Packages

    /// The modules the project's Swift files import, for telling which packages the app actually uses.
    func importedModules() -> Set<String> {
        let sources = project.fileOrder.compactMap { texts[$0] ?? (try? store.read(file: $0, in: project.id)) }
        return ImportScanner.modules(in: sources)
    }

    // MARK: Assets

    var assetDirectory: URL { store.assetStore(for: project.id).directory }

    /// The project's test files (`Tests/<name>.swift`), which only the agent writes; shown read-only.
    private(set) var testFiles: [String] = []

    /// A test file's text for the read-only Tests sheet; nil when it can't be read.
    func testFileContents(_ path: String) -> String? { try? store.read(path: path, in: project.id) }

    /// Re-reads `Assets/` and `Tests/` (the agent writes there behind the model's back); call when a request finishes.
    func refreshAssets() {
        testFiles = (try? store.testFiles(of: project.id)) ?? []
        assets = store.assetStore(for: project.id).list()
        assetFolders = store.assetStore(for: project.id).folders()
        attachments = store.attachmentStore(for: project.id).list()
        refreshRootFiles()
    }

    var attachmentDirectory: URL { store.attachmentStore(for: project.id).directory }

    /// Adds files picked in the Assets sheet straight to `Assets/`. Returns one line per file that couldn't be added.
    func importAssets(_ staged: [AttachmentStager.Staged]) -> String? {
        var failures: [String] = []
        for item in staged {
            switch item.result {
            case .failure(let reject):
                failures.append("\(item.name): \(reject.reason)")
            case .success(let file):
                let result = AssetImporter.importAsset(staged: file, into: store.assetStore(for: project.id),
                                                       swiftFiles: project.fileOrder)
                if case .failure(let error) = result { failures.append("\(item.name): \(error.reason)") }
                try? FileManager.default.removeItem(at: file.url)
            }
        }
        refreshAssets()
        sourceChanged()
        return failures.isEmpty ? nil : failures.joined(separator: "\n")
    }

    func deleteAttachment(_ name: String) {
        perform {
            try store.attachmentStore(for: project.id).delete(name: name)
            refreshAssets()
        }
    }

    /// Re-reads the approved domains: the agent's chat saves an approval behind the model's back.
    func refreshDomains() {
        if let saved = try? store.load(project.id).allowedDomains { project.allowedDomains = saved }
    }

    /// Forgets an approved network domain. The agent asks again if it needs it.
    func removeDomain(_ domain: String) {
        perform { project = try store.removeDomain(domain, from: project.id) }
    }

    // Folder actions answer with a sentence for the sheet's alert, or nil on success.

    func createAssetFolder(_ name: String, in parent: String?) -> String? {
        organize { try $0.createFolder(named: name, in: parent).get() }
    }

    func moveAsset(_ path: String, to folder: String?) -> String? {
        organize { try $0.move(path, to: folder).get() }
    }

    func renameAsset(_ path: String, to name: String) -> String? {
        organize { try $0.rename(path, to: name).get() }
    }

    func deleteAssetFolder(_ path: String) -> String? {
        organize { try $0.deleteFolder(path).get() }
    }

    private func organize<T>(_ action: (AssetOrganizer) throws -> T) -> String? {
        defer {
            if let saved = try? store.load(project.id) { project = saved }
            refreshAssets()
            sourceChanged()
        }
        do { _ = try action(try store.assetOrganizer(for: project.id)); return nil } catch {
            return error.localizedDescription
        }
    }

    func deleteAsset(_ name: String) {
        perform {
            try store.assetStore(for: project.id).delete(name: name)
            project = try store.load(project.id)
            refreshAssets()
            sourceChanged()
        }
    }

    var diagnostics: [Diagnostic] { lastReport?.diagnostics ?? [] }
    var selectedText: String { selectedFile.flatMap { texts[$0] } ?? "" }

    /// Something a build reads has changed. Also for the sheets that write it themselves (Build Settings, Packages).
    func sourceChanged() { sourceRevision += 1 }

    // MARK: Root files

    private func refreshRootFiles() {
        textRootFiles = store.rootFiles(in: project.id).filter(\.isText)
    }

    private func rootFile(_ name: String) -> ProjectRootFile? { textRootFiles.first { $0.rawValue == name } }

    /// Whether the file's bytes are text the editor can show, and so save again without loss.
    func isEditorText(_ file: ProjectRootFile) -> Bool { (try? rootText(file)) != nil }

    private func rootText(_ file: ProjectRootFile) throws -> String {
        let data = try store.readRootFile(file, in: project.id) ?? Data()
        guard let text = String(data: data, encoding: .utf8) else { throw ProjectRootFileError.unreadable(file) }
        return text
    }

    /// One of the project's plists as the settings screen edits it, as saved.
    func document<Document: ProjectRootDocument>() throws -> Document { try store.readDocument(Document.self, in: project.id) }

    /// Applies a settings edit on top of what was typed in the editor, whose text then follows the file. Refused while that
    /// text can't be saved: the edit would replace it.
    func editDocument<Document: ProjectRootDocument>(_ change: (Document) throws -> Document) throws -> Document {
        let name = Document.file.rawValue
        flush()
        guard !dirty.contains(name) else { throw ProjectRootFileError.writeFailed(Document.file) }
        let edited = try store.editDocument(Document.self, in: project.id, change)
        refreshRootFiles()
        let text = rootFile(name).flatMap { try? rootText($0) }
        guard texts[name] != nil, texts[name] != text else { return edited }
        texts[name] = text
        highlights[name] = nil
        if text == nil, selectedFile == name { selectFirstFile() }
        return edited
    }

    /// Opens one of the project's plists, starting an empty one when there is none, at `diagnostic`'s place if it has one.
    func openRootFile(_ file: ProjectRootFile, at diagnostic: Diagnostic? = nil) {
        perform {
            try store.createPlistIfMissing(file, in: project.id)
            refreshRootFiles()
            if let diagnostic { open(diagnostic) } else { select(file.rawValue) }
        }
    }

    // MARK: Files

    private func isOpenable(_ file: String) -> Bool { project.fileOrder.contains(file) || rootFile(file) != nil }

    func select(_ file: String) {
        guard isOpenable(file) else { return }
        if texts[file] == nil { texts[file] = load(file) }
        // A root file that can't be shown has no text here: an empty editor would save over it.
        guard texts[file] != nil else { return }
        selectedFile = file
    }

    private func selectFirstFile() {
        selectedFile = nil
        if let first = project.fileOrder.first { select(first) }
    }

    func textChanged(_ text: String, in file: String) {
        guard texts[file] != text else { return }
        texts[file] = text
        dirty.insert(file)
        sourceChanged()
        scheduleAutosave()
    }

    func addFile(named raw: String) {
        let name = Self.normalizedFileName(raw)
        perform {
            project = try store.addFile(project.id, name: name, contents: "import SwiftUI\n\n")
            sourceChanged()
            select(name)
        }
    }

    func renameFile(_ old: String, to raw: String) {
        let new = Self.normalizedFileName(raw)
        guard new != old else { return }
        flush()
        perform {
            project = try store.renameFile(project.id, from: old, to: new)
            texts[new] = texts.removeValue(forKey: old)
            highlights[new] = highlights.removeValue(forKey: old)
            if selectedFile == old { selectedFile = new }
            sourceChanged()
        }
    }

    func deleteFile(_ file: String) {
        perform {
            if let root = rootFile(file) {
                try store.deleteRootFile(root, in: project.id)
                refreshRootFiles()
            } else {
                project = try store.deleteFile(project.id, name: file)
            }
            texts[file] = nil
            dirty.remove(file)
            highlights[file] = nil
            sourceChanged()
            if selectedFile == file { selectFirstFile() }
        }
    }

    /// Drag-and-drop: `file` takes `target`'s position.
    func moveFile(_ file: String, onto target: String) {
        let order = FileOrder.moving(file, onto: target, in: project.fileOrder)
        guard order != project.fileOrder else { return }
        perform {
            project = try store.reorderFiles(projectID: project.id, order: order)
            sourceChanged()
        }
    }

    /// Appends ".swift" when the user typed a bare name.
    static func normalizedFileName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix(".swift") || trimmed.isEmpty ? trimmed : trimmed + ".swift"
    }

    // MARK: Autosave

    /// Writes every unsaved file now and cancels any pending autosave. Returns false if a file couldn't be saved;
    /// it then stays dirty (and `errorMessage` says which), so nothing the user typed is dropped.
    @discardableResult
    func flush() -> Bool {
        autosaveTask?.cancel()
        autosaveTask = nil
        for file in dirty.sorted() {
            guard let text = texts[file] else { continue }
            do {
                if let root = ProjectRootFile(rawValue: file) {
                    try store.writeRootFile(root, Data(text.utf8), in: project.id)
                } else {
                    try store.write(file: file, contents: text, in: project.id)
                }
                dirty.remove(file)
            } catch {
                errorMessage = String(localized: "Couldn't save \(file): \(error.localizedDescription)")
            }
        }
        return dirty.isEmpty
    }

    /// Re-reads the project from disk after something else (the agent, Undo) changed its files. A file with unsaved
    /// edits (one that failed to save) keeps its buffer and stays dirty, so a reload never discards typing; its
    /// autosave is rescheduled. Keeps the open file when it still exists.
    func reload() {
        autosaveTask?.cancel()
        autosaveTask = nil
        do { project = try store.load(project.id) } catch {
            errorMessage = String(localized: "Couldn't reload the project: \(error.localizedDescription)")
            if !dirty.isEmpty { scheduleAutosave() }
            return
        }
        refreshRootFiles()
        sourceChanged()
        texts = texts.filter { dirty.contains($0.key) }
        highlights = [:]
        jump = nil
        if !dirty.isEmpty { scheduleAutosave() }
        let keep = selectedFile.flatMap { isOpenable($0) ? $0 : nil }
        selectedFile = nil
        if let target = keep ?? project.fileOrder.first(where: { $0 == "ContentView.swift" }) ?? project.fileOrder.first {
            select(target)
        }
    }

    private func scheduleAutosave() {
        autosaveTask?.cancel()
        let delay = autosaveDelay
        autosaveTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    // MARK: Build

    func build() async {
        guard !isBuilding else { return }
        flush()
        guard dirty.isEmpty else { return }  // a save failed; errorMessage says which
        highlights = [:]
        jump = nil
        isBuilding = true
        phase = nil
        let report = await builder.build(project) { [weak self] in self?.phase = $0 }
        let finished = now()
        phase = nil
        isBuilding = false
        missingSDK = report.missingSDKVersion.map(MissingSDKRequest.init)
        guard report.didRun else { return }  // refused; the builder's `notice` says why
        lastReport = report
        session.record(projectID: project.id, projectName: project.name, report: report, at: finished)
    }

    // MARK: Diagnostics

    /// Opens the diagnostic's file, scrolls to its line, selects and highlights the position.
    func open(_ diagnostic: Diagnostic) {
        guard let file = diagnostic.file, isOpenable(file) else { return }
        select(file)
        guard selectedFile == file else { return }
        let range = SourcePosition.utf16Range(text: texts[file] ?? "", line: diagnostic.line, column: diagnostic.column)
        let highlight = EditorHighlight(id: Self.highlightID(diagnostic), range: range, severity: diagnostic.severity)
        var fileHighlights = highlights[file] ?? []
        if !fileHighlights.contains(where: { $0.id == highlight.id }) { fileHighlights.append(highlight) }
        highlights[file] = fileHighlights
        jump = EditorJump(file: file, lineIndex: max(diagnostic.line - 1, 0), range: range)
    }

    /// Takes away the highlights `open` painted for these, once a build no longer reports them.
    func removeHighlights(of diagnostics: [Diagnostic]) {
        let gone = Set(diagnostics.map(Self.highlightID))
        highlights = highlights.mapValues { $0.filter { !gone.contains($0.id) } }
    }

    private static func highlightID(_ diagnostic: Diagnostic) -> String {
        "\(diagnostic.line):\(diagnostic.column):\(diagnostic.message)"
    }

    // MARK: Helpers

    /// Nil only for a root file that can't be shown as text.
    private func load(_ file: String) -> String? {
        let root = rootFile(file)
        do {
            if let root { return try rootText(root) }
            return try store.read(file: file, in: project.id)
        } catch {
            errorMessage = String(localized: "Couldn't open \(file): \(error.localizedDescription)")
            return root == nil ? "" : nil
        }
    }

    private func perform(_ body: () throws -> Void) {
        do { try body() } catch { errorMessage = error.localizedDescription }
    }
}
