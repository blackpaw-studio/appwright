import EditRunKit
import SwiftUI

/// A permission's message as a row shows it and the sheet edits it. Without a permission it is a new one.
struct PermissionMessageDraft: Identifiable {
    let permission: UsagePermission?
    let text: String
    var id: String { permission?.id ?? "" }
    var title: String { permission?.title ?? "" }
}

/// Adds, changes or deletes one permission message.
struct PermissionMessageSheet: View {
    let draft: PermissionMessageDraft
    /// The permissions a new message can be for.
    let available: [UsagePermission]
    let isLocked: Bool
    /// Saves the text, or removes the message for nil.
    let onSave: (UsagePermission, String?) -> Void

    @State private var permission: UsagePermission?
    @State private var text: String
    @Environment(\.dismiss) private var dismiss

    init(draft: PermissionMessageDraft, available: [UsagePermission], isLocked: Bool,
         onSave: @escaping (UsagePermission, String?) -> Void) {
        self.draft = draft
        self.available = available
        self.isLocked = isLocked
        self.onSave = onSave
        _permission = State(initialValue: draft.permission)
        _text = State(initialValue: draft.text)
    }

    private var isNew: Bool { draft.permission == nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if isNew {
                        Picker(String(localized: "Permission", comment: "An iOS permission an app asks for, such as Camera"), selection: $permission) {
                            Text("Choose", comment: "Picker value when no permission is chosen yet").tag(UsagePermission?.none)
                            ForEach(available) { Text(verbatim: $0.title).tag(Optional($0)) }
                        }
                        .pickerStyle(.navigationLink)
                    } else {
                        LabeledContent("Permission") { Text(verbatim: draft.title) }
                    }
                } footer: {
                    if let permission { Text(verbatim: permission.key) }
                }
                Section {
                    TextField("Message", text: $text, prompt: Text("Why your app asks"), axis: .vertical)
                        .lineLimit(3...10)
                        .accessibilityLabel("Message")
                } header: {
                    Text("Message", comment: "The text iOS shows when an app asks for a permission")
                } footer: {
                    Text("Say what your app uses it for, like “Scan receipts to add them to your list.”")
                }
                if !isNew {
                    Section { Button("Delete Message", role: .destructive) { save(nil) } }
                }
            }
            .disabled(isLocked)
            .settingsAccessibilityLayout()
            .navigationTitle(isNew ? "New Message" : "Edit Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(text) }
                        .disabled(isLocked || permission == nil || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save(_ text: String?) {
        guard let permission else { return }
        // First, so a failure's alert has the screen underneath to come up on.
        dismiss()
        onSave(permission, text)
    }
}
