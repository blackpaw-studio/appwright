import AgentKit
import EditRunKit
import SwiftUI

/// The entitlements part of the settings screen: App Groups and Game Center. Shown only while entitlements are offered.
struct EntitlementsSections: View {
    let model: InfoEntitlementsModel
    let onOpenFile: (ProjectRootFile, Diagnostic?) -> Void

    @State private var groupDraft = ""
    @State private var groupError: String?
    @FocusState private var isEditingGroup: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        switch model.entitlements {
        case .broken(let problem):
            RootFileProblemSection(file: .entitlements, problem: problem, onOpen: onOpenFile)
        case .ready(let document):
            appGroupsSection(document)
            gameCenterSection(document)
        }
    }

    private func appGroupsSection(_ document: EntitlementsDocument) -> some View {
        Section {
            ForEach(document.appGroups, id: \.self) { group in
                // Breaks after a period instead of in the middle of a word.
                Text(verbatim: group.replacingOccurrences(of: ".", with: ".\u{200B}")).font(.body.monospaced())
                    .accessibilityLabel(Text(verbatim: group))
            }
            .onDelete { offsets in
                let removed = offsets.map { document.appGroups[$0] }
                model.editEntitlements { try $0.settingAppGroups($0.appGroups.filter { !removed.contains($0) }) }
            }
            addGroupRow
            if let groupError {
                Label(groupError, systemImage: "exclamationmark.triangle.fill") // l10n: String
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("App Groups")
        } footer: {
            Text("Lets your exported apps share data. The app that signs yours usually keeps App Groups, and may add your team ID to their names.")
        }
    }

    /// The field and its Add button side by side, stacked at accessibility text sizes so neither is squeezed.
    private var addGroupRow: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                  : AnyLayout(HStackLayout())
        return layout {
            TextField(String(localized: "App Group", comment: "Field for one App Group identifier; App Group is Apple's name"), text: $groupDraft, prompt: Text(verbatim: "group.com.example.app"))
                .accessibilityLabel("App Group")
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .font(.body.monospaced())
                .submitLabel(.done)
                .focused($isEditingGroup)
                .onSubmit(addGroup)
                .onChange(of: groupDraft) { groupError = nil }
            Button("Add", action: addGroup)
                .disabled(groupDraft.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func gameCenterSection(_ document: EntitlementsDocument) -> some View {
        Section {
            Toggle("Game Center", isOn: Binding(get: { document.hasGameCenter }, set: { isOn in model.editEntitlements { $0.settingGameCenter(isOn) } }))
        } footer: {
            Text("The app that signs yours may leave Game Center out. Apps running inside Appwright always have Appwright's entitlements.")
        }
    }

    private func addGroup() {
        let group = groupDraft.trimmingCharacters(in: .whitespaces)
        guard !group.isEmpty else { return }
        do { _ = try EntitlementsDocument().settingAppGroups([group]) } catch {
            groupError = error.localizedDescription
            // The keyboard would cover the message under the field.
            isEditingGroup = false
            return
        }
        if model.editEntitlements({ try $0.settingAppGroups($0.appGroups + [group]) }) { groupDraft = "" }
    }
}
