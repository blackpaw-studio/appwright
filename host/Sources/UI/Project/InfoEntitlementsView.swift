import AgentKit
import EditRunKit
import SwiftUI

/// The project's own Info.plist keys, and its entitlements once those are offered. It edits `Info.plist` and
/// `App.entitlements` directly, so they stay the source of truth, and opens either one in the code editor.
struct InfoEntitlementsView: View {
    /// The agent is working: the files are its to change until it finishes.
    let isLocked: Bool
    let isEmbedded: Bool
    /// Closes the settings and shows the file in the editor, at a problem's place if there is one.
    let onOpenFile: (ProjectRootFile, Diagnostic?) -> Void

    /// `-show-entitlements` (screenshot scenes) shows the section before it is offered.
    static let showsEntitlements = ProjectRootFile.offersEntitlements || DebugLaunch.contains("-show-entitlements")
    static var title: LocalizedStringResource { showsEntitlements
        ? LocalizedStringResource("Info & Entitlements", comment: "Title of the screen for a project's Info.plist and entitlements")
        : LocalizedStringResource("Info", comment: "Title of the screen for a project's Info.plist: its app information") }

    private let sourceRevision: () -> Int
    private let onLateChange: () -> Void
    @State private var model: InfoEntitlementsModel
    @State private var versionDraft: String
    @State private var versionError: String?
    /// The file's version before it was typed over, which an invalid one leaves in place.
    @State private var versionBefore: String?
    /// The file's version as the field last saved or read it. Any other in the file was written by someone else.
    @State private var versionSaved: String?
    @State private var message: PermissionMessageDraft?
    @FocusState private var isEditingVersion: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    init(editor: ProjectEditorModel, isLocked: Bool, isEmbedded: Bool = false,
         onOpenFile: @escaping (ProjectRootFile, Diagnostic?) -> Void) {
        self.isLocked = isLocked
        self.isEmbedded = isEmbedded
        self.onOpenFile = onOpenFile
        sourceRevision = { editor.sourceRevision }
        onLateChange = editor.sourceChanged
        let model = InfoEntitlementsModel(editor: editor)
        _model = State(initialValue: model)
        _versionDraft = State(initialValue: Self.version(in: model) ?? "")
        _versionBefore = State(initialValue: Self.version(in: model))
        _versionSaved = State(initialValue: Self.version(in: model))
    }

    var body: some View {
        SheetStack(isEmbedded: isEmbedded) {
            ScrollViewReader { proxy in
                Form {
                    if isLocked { lockedSection }
                    switch model.info {
                    case .ready(let document): infoSections(document)
                    case .broken(let problem): RootFileProblemSection(file: .infoPlist, problem: problem, onOpen: onOpenFile)
                    }
                    if Self.showsEntitlements { EntitlementsSections(model: model, onOpenFile: onOpenFile) }
                    filesSection.id(Self.filesID)
                }
                .task {
                    // Screenshot scenes only: show the end of the form, which sits below the fold.
                    guard DebugLaunch.startsScrolledToBottom else { return }
                    try? await Task.sleep(for: .milliseconds(500))
                    proxy.scrollTo(Self.filesID, anchor: .top)
                }
            }
            .disabled(isLocked)
            .settingsAccessibilityLayout()
            .navigationTitle(Text(Self.title)) // l10n: LocalizedStringResource
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { if !isEmbedded { ToolbarItem(placement: .confirmationAction) { Button("Done") { finishVersion(); dismiss() } } } }
            .sheet(item: $message) { draft in
                PermissionMessageSheet(draft: draft, available: availablePermissions, isLocked: isLocked) { permission, text in
                    model.editInfo { $0.settingUsage(text, for: permission) }
                }
            }
            .alert("Couldn't Save", isPresented: Binding(get: { model.saveError != nil }, set: { if !$0 { model.saveError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(model.saveError ?? "") } // l10n: Error
            .onAppear(perform: reload)
            // Swiped away with the keyboard up. The sheet may have reported its changes already, so this one reports itself.
            .onDisappear { if finishVersion() { onLateChange() } }
            .onChange(of: isLocked) { reload() }
            // The agent and Undo write the files behind this screen's back.
            .onChange(of: sourceRevision()) { reload() }
        }
    }

    private static let filesID = "files"

    // MARK: Sections

    private var lockedSection: some View {
        Section {
            Label {
                if Self.showsEntitlements {
                    Text("The agent is working. Info and entitlements unlock when it finishes.")
                } else {
                    Text("The agent is working. Info unlocks when it finishes.")
                }
            } icon: { Image(systemName: "lock.fill") }
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func infoSections(_ document: InfoPlistDocument) -> some View {
        versionSection
        permissionsSection(document)
        Section {
            ForEach(OrientationDevice.allCases, id: \.self) { device in
                NavigationLink {
                    OrientationsView(model: model, device: device, isLocked: isLocked)
                } label: {
                    LabeledContent { Text(OrientationsView.summary(document, device)) } label: { Text(device.title) } // l10n: OrientationsView
                }
            }
        } header: {
            Text("Orientations", comment: "Section header: screen orientations, such as portrait and landscape")
        } footer: {
            Text("The ways your app can turn once it's exported.")
        }
    }

    private var versionSection: some View {
        Section {
            LabeledContent("Version") {
                TextField("Version", text: $versionDraft, prompt: Text(verbatim: InfoPlistDocument.defaultMarketingVersion))
                    .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($isEditingVersion)
                    .onChange(of: versionDraft) { _, draft in saveVersion(draft) }
                    .onChange(of: isEditingVersion) { _, isEditing in if !isEditing { finishVersion() } }
            }
            if let versionError {
                Label(versionError, systemImage: "exclamationmark.triangle.fill") // l10n: String
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } footer: {
            Text("The version people see. Appwright numbers the builds.")
        }
    }

    private func permissionsSection(_ document: InfoPlistDocument) -> some View {
        let messages = document.usageDescriptions
            .compactMap { key, text in UsagePermission(key: key).map { PermissionMessageDraft(permission: $0, text: text) } }
            .sorted { ($0.title, $0.id) < ($1.title, $1.id) }
        return Section {
            ForEach(messages) { message in
                Button { self.message = message } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: message.title).foregroundStyle(isLocked ? Color.secondary : .primary)
                        Text(verbatim: message.text)
                            .font(.subheadline)
                            // Not `.secondary`, which in a button is a pale tint.
                            .foregroundStyle(Color.secondary)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityHint("Edits the message")
            }
            .onDelete { offsets in
                let removed = offsets.compactMap { messages[$0].permission }
                model.editInfo { removed.reduce($0) { $0.settingUsage(nil, for: $1) } }
            }
            if !isLocked, !availablePermissions.isEmpty {
                Button("Add Permission Message", systemImage: "plus") { message = PermissionMessageDraft(permission: nil, text: "") }
            }
        } header: {
            Text("Permission messages")
        } footer: {
            Text("What iOS shows when your exported app asks for a permission. Yours replace the text Appwright adds for most of them.")
        }
    }

    /// The files that can be read. The others have their own button beside the problem.
    @ViewBuilder private var filesSection: some View {
        let files = openableFiles
        if !files.isEmpty {
            Section {
                ForEach(files, id: \.self) { file in
                    Button { finishVersion(); onOpenFile(file, nil) } label: {
                        if model.hasFile(file) { Text("Open \(file.rawValue)", comment: "Button: open this file in the editor") }
                        else { Text("Create \(file.rawValue)", comment: "Button: create this missing file") }
                    }
                }
            } header: {
                Text("Edit as text", comment: "Section header over buttons that open the files in the code editor")
            } footer: {
                if files.contains(.infoPlist) {
                    Text("For everything else in Info.plist. Appwright sets the bundle ID, build number, minimum iOS and icon itself.")
                }
            }
        }
    }

    // MARK: State

    /// The permissions without a message, for the add sheet's list.
    private var availablePermissions: [UsagePermission] {
        guard case .ready(let document) = model.info else { return [] }
        let used = document.usageDescriptions
        return UsagePermission.common.filter { used[$0.key] == nil }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private var openableFiles: [ProjectRootFile] {
        var files: [ProjectRootFile] = []
        if case .ready = model.info { files.append(.infoPlist) }
        if Self.showsEntitlements, case .ready = model.entitlements { files.append(.entitlements) }
        return files
    }

    private static func version(in model: InfoEntitlementsModel) -> String? {
        if case .ready(let document) = model.info { document.marketingVersion } else { nil }
    }

    private func reload() {
        model.reload()
        let saved = Self.version(in: model)
        // Typing saves as it goes, so the field is left alone, unless the version changed under it (Undo): leaving
        // would write the old one back.
        guard !isEditingVersion || saved != versionSaved else { return }
        versionSaved = saved
        versionBefore = saved
        if versionDraft != saved ?? "" { versionDraft = saved ?? ""; versionError = nil }
    }

    /// Saves as it is typed, so closing the sheet loses nothing.
    private func saveVersion(_ draft: String) {
        versionError = nil
        guard draft != Self.version(in: model) ?? "" else { return }
        model.editInfo { $0.typingMarketingVersion(draft, over: versionBefore) }
        versionSaved = Self.version(in: model)
    }

    /// Done typing, or leaving: an empty version loses its key only now, and one that isn't valid says so. The file's own is
    /// fine, whatever it looks like. Returns whether the file changed.
    @discardableResult
    private func finishVersion() -> Bool {
        // The agent has the file now: what it holds counts, not what was half-typed.
        guard !isLocked else { reload(); return false }
        let saved = Self.version(in: model)
        guard versionDraft != saved ?? "" else { versionBefore = saved; return false }
        guard model.editInfo({ $0.enteringMarketingVersion(versionDraft, over: versionBefore) }) else { return false }
        versionSaved = Self.version(in: model)
        do {
            _ = try InfoPlistDocument().settingMarketingVersion(versionDraft)
            versionBefore = Self.version(in: model)
        } catch { versionError = error.localizedDescription }
        return Self.version(in: model) != saved
    }
}

/// Takes the place of a file's settings while the file can't be read. Nothing here writes to it.
struct RootFileProblemSection: View {
    let file: ProjectRootFile
    let problem: InfoEntitlementsModel.Problem
    let onOpen: (ProjectRootFile, Diagnostic?) -> Void

    var body: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(problem.message) // l10n: Error
                    // The parser's own messages name it already.
                    if let line = problem.line, !problem.message.contains("line \(line)") {
                        Text("Line \(String(line))", comment: "Where a file has a problem; the value is a line number").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
            .accessibilityElement(children: .combine)
            if problem.isEditorText {
                Button("Open in Editor") { onOpen(file, problem.diagnostic) }
            }
        } footer: {
            Text("These settings come back once \(file.rawValue) can be read. Appwright won't change it until then.")
        }
    }
}
