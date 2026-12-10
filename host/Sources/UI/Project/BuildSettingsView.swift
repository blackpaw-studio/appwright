import EditRunKit
import SwiftUI

/// A project's compiler settings: Swift language mode, strict concurrency, optimization and custom flags, with the
/// minimum iOS the build targets (read-only: it follows the iPhone). Every change goes through `BuildSettings.setting`,
/// the same validation the agent's `set_build_setting` tool uses, and is saved at once.
struct BuildSettingsView: View {
    let store: ProjectStore
    let projectID: UUID
    /// "27.2 (this iPhone)": the resolved minimum iOS and where it comes from.
    let minimumOSLabel: String
    /// The agent is working: it was told the settings when it started, so they stay put until it finishes.
    let isLocked: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var settings: BuildSettings
    @State private var flagDraft: String
    @State private var flagError: String?
    @State private var saveError: String?

    init(store: ProjectStore, projectID: UUID, minimumOSLabel: String, isLocked: Bool, initialFlagDraft: String = "") {
        self.store = store
        self.projectID = projectID
        self.minimumOSLabel = minimumOSLabel
        self.isLocked = isLocked
        _settings = State(initialValue: (try? store.load(projectID).build) ?? .default)
        _flagDraft = State(initialValue: initialFlagDraft)
        _flagError = State(initialValue: Self.error(forFlag: initialFlagDraft))
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    if isLocked { lockedSection }
                    minimumOSSection
                    languageModeSection
                    concurrencySection
                    optimizationSection
                    flagsSection.id(Self.flagsID)
                }
                .task {
                    // Screenshot scenes only: show the end of the form, which sits below the fold at large text sizes.
                    guard DebugLaunch.startsScrolledToBottom else { return }
                    try? await Task.sleep(for: .milliseconds(500))
                    proxy.scrollTo(Self.flagsID, anchor: .bottom)
                }
            }
            .disabled(isLocked)
            .settingsAccessibilityLayout()
            .navigationTitle("Build Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("Couldn't Save", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(saveError ?? "") }
            .onChange(of: isLocked) { _, locked in
                if !locked { settings = (try? store.load(projectID).build) ?? settings }
            }
        }
    }

    private static let flagsID = "flags"

    // MARK: Sections

    private var lockedSection: some View {
        Section {
            Label("The agent is working. Build settings unlock when it finishes.", systemImage: "lock.fill")
                .foregroundStyle(.secondary)
        }
    }

    private var minimumOSSection: some View {
        Section {
            LabeledContent("Minimum iOS", value: minimumOSLabel)
        } footer: {
            Text("Your app can use any API up to this version without an availability check.")
        }
    }

    private var languageModeSection: some View {
        Section {
            Picker("Swift language mode", selection: binding(.swiftVersion, value: { String($0.swiftMode.rawValue) })) {
                ForEach(SwiftLanguageMode.allCases, id: \.self) { Text("Swift \($0.rawValue)").tag(String($0.rawValue)) }
            }
        } footer: {
            Text("Swift 6 turns data-race warnings into errors.")
        }
    }

    private var concurrencySection: some View {
        Section {
            Picker("Strict concurrency", selection: binding(.strictConcurrency, value: { $0.effectiveConcurrency.rawValue })) {
                ForEach(StrictConcurrency.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0.rawValue) }
            }
            .disabled(settings.swiftMode == .six)
        } footer: {
            Text(settings.swiftMode == .six ? "Swift 6 always uses Complete."
                                            : "How strictly the compiler checks code that runs at the same time.")
        }
    }

    private var optimizationSection: some View {
        Section {
            Picker("Optimization", selection: binding(.optimization, value: { $0.optimization.rawValue })) {
                ForEach(Optimization.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0.rawValue) }
            }
        } footer: {
            Text("Release runs faster but builds slower and is harder to debug.")
        }
    }

    private var flagsSection: some View {
        Section {
            // Long names break after an underscore instead of being hyphenated mid-word.
            ForEach(settings.customFlags, id: \.self) {
                Text($0.replacingOccurrences(of: "_", with: "_\u{200B}")).font(.body.monospaced())
                    .accessibilityLabel($0)
            }
            .onDelete(perform: removeFlags)
            addFlagRow
            if let flagError {
                Label(flagError, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Custom flags")
        } footer: {
            Text("Names you can test with `#if`, like `SHOW_DEBUG_MENU`.")
        }
    }

    /// The field and its Add button side by side, stacked at accessibility text sizes so neither is squeezed.
    private var addFlagRow: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                  : AnyLayout(HStackLayout())
        return layout {
            TextField("Flag name", text: $flagDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.body.monospaced())
                .submitLabel(.done)
                .onSubmit(addFlag)
                .onChange(of: flagDraft) { _, _ in flagError = nil }
            Button("Add", action: addFlag)
                .disabled(flagDraft.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    // MARK: Changes

    /// A picker selection backed by the setting: reads `value(settings)`, and writes through `BuildSettings.setting`.
    private func binding(_ key: BuildSettings.Key, value: @escaping (BuildSettings) -> String) -> Binding<String> {
        Binding(get: { value(settings) }, set: { apply(key, $0) })
    }

    private func apply(_ key: BuildSettings.Key, _ value: String) {
        do {
            let updated = try settings.setting(key, to: value)
            try store.setBuildSettings(projectID, updated)
            settings = updated
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func addFlag() {
        let name = flagDraft.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        if let message = Self.error(forFlag: name) { flagError = message; return }
        apply(.customFlags, (settings.customFlags + [name]).joined(separator: " "))
        flagDraft = ""
        flagError = nil
    }

    private func removeFlags(at offsets: IndexSet) {
        var flags = settings.customFlags
        flags.remove(atOffsets: offsets)
        apply(.customFlags, flags.joined(separator: " "))
    }

    /// Why `draft` can't be a flag name, in the words the agent's tool gives; nil when it can (or is empty).
    private static func error(forFlag draft: String) -> String? {
        let name = draft.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        do { _ = try BuildSettings.default.setting(.customFlags, to: name) } catch { return error.localizedDescription }
        return name.contains(where: { $0.isWhitespace || $0 == "," }) ? "Add one flag name at a time." : nil
    }
}
