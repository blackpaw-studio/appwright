import EditRunKit
import SwiftUI
import UIKit

/// Explains what exporting does, packages the app, and offers two ways to hand the `.ipa` over: the Open-in menu
/// (the store's file importer takes it from there) or a copy saved to Files. Signing and installing are the store's job (SideStore or AltStore),
/// so nothing here promises an install. The export file stays on disk until the next export or project delete.
struct ExportToStoreSheet: View {
    let app: BuiltApp
    let icons: ProjectIconLoader
    /// The store that installed Appwright, when known: it names the title, buttons and hints.
    var store: SigningStore?
    /// Whether a guest's full-screen cover is up, which makes this sheet disappear without being dismissed.
    var isCovered: () -> Bool = { false }
    @State var model: ExportModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .headline) private var badgeSize: CGFloat = 30

    @State private var handoff: ExportHandoff
    @State private var isSavingToFiles = false
    @State private var presenter = OpenInMenuPresenter()
    @State private var anchor = UIView()

    init(app: BuiltApp, icons: ProjectIconLoader, model: ExportModel, store: SigningStore?,
         isCovered: @escaping () -> Bool = { false }) {
        self.app = app
        self.icons = icons
        self.store = store
        self.isCovered = isCovered
        _model = State(initialValue: model)
        _handoff = State(initialValue: ExportHandoff(store: store))
    }

    private var readyFile: URL? {
        if case .ready(let url) = model.flow.activity { return url }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    preview
                    notes
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                exportControls
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
            }
            .navigationTitle(StoreCopy.exportTitle)  // l10n: StoreCopy
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold) }
            }
            .task { await model.start() }
            .onDisappear { model.sheetHidden(isCovered: isCovered()) }
            .sheet(isPresented: $isSavingToFiles) {
                if let readyFile {
                    SaveToFilesPicker(url: readyFile) { saved in
                        isSavingToFiles = false
                        handoff.saveFinished(saved: saved)
                    }
                }
            }
        }
    }

    // MARK: Preview

    private var preview: some View {
        VStack(spacing: 10) {
            ProjectIconView(icons: icons, projectID: app.id, icon: app.icon, size: 112)
                .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
            Text(verbatim: app.name)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            Text(StoreCopy.exportSummary)  // l10n: StoreCopy
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            buildStatus
        }
        .padding(.top, 16)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Export \(app.name)")
    }

    // MARK: Notes

    private var notes: some View {
        VStack(spacing: 12) {
            note(symbol: "arrow.down.app", text: StoreCopy.exportOpenNote(store))
            note(symbol: "square.stack.3d.up", text: StoreCopy.limitsNote(store))
            // At accessibility sizes two pinned buttons would cover half the screen, so the second one scrolls with the notes.
            if isSecondaryInline, let secondary = model.flow.secondary { actionButton(secondary, isProminent: false) }
        }
    }

    private func note(symbol: String, text: String) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 14))
        return layout {
            Image(systemName: symbol)
                .font(.headline)
                .foregroundStyle(Color.accentColor)
                .frame(width: badgeSize)
                .accessibilityHidden(true)
            Text(text)  // l10n: StoreCopy
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: Build status

    /// Which build the export packages, and, when the project has moved on, that it has. Unknown never reads as current.
    @ViewBuilder
    private var buildStatus: some View {
        let flow = model.flow
        if flow.hasSnapshot {
            VStack(spacing: 4) {
                Text(StoreCopy.exportBuildLine(number: flow.build?.number, relativeDate: relativeDate(flow.build?.date)))  // l10n: StoreCopy
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                if flow.hasChangesSinceBuild {
                    Label {
                        Text(StoreCopy.exportChangedNotice).foregroundStyle(.primary)  // l10n: StoreCopy
                    } icon: {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                    }
                    .font(.footnote)
                } else if flow.freshness == .unknown {
                    Text(StoreCopy.exportUnknownNotice)  // l10n: StoreCopy
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }

    private func relativeDate(_ date: Date?) -> String? {
        date.map { $0.formatted(.relative(presentation: .named, unitsStyle: .wide)) }
    }

    // MARK: Export

    private var exportControls: some View {
        let flow = model.flow
        return VStack(spacing: 10) {
            if let readyFile {
                handoffButtons(for: readyFile)
            } else if let busy = busyText {
                Button {} label: {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(busy)  // l10n: BuildPhase.title, busyText
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(true)
            } else {
                if let primary = flow.primary { actionButton(primary, isProminent: true) }
                if !isSecondaryInline, let secondary = flow.secondary { actionButton(secondary, isProminent: false) }
            }
            if let message = failureMessage {
                Text(message)  // l10n: ExportFlow, ExportHandoff
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Error: \(message)")
            }
        }
    }

    private var isSecondaryInline: Bool {
        dynamicTypeSize.isAccessibilitySize && readyFile == nil && !model.flow.isBusy
    }

    private var busyText: String? {
        switch model.flow.activity {
        case .rebuilding(let phase): phase
        case .exporting: String(localized: "Exporting…")
        default: nil
        }
    }

    private var failureMessage: String? {
        switch model.flow.activity {
        case .rebuildFailed(let message), .exportFailed(let message): message
        default: nil
        }
    }

    @ViewBuilder
    private func actionButton(_ control: ExportFlow.Control, isProminent: Bool) -> some View {
        let button = Button { model.perform(control.action) } label: {
            Label(title(for: control.action, isPrimary: isProminent), systemImage: symbol(for: control.action))  // l10n: title(for:)
                .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .disabled(!control.isEnabled)
        if isProminent { button.buttonStyle(.borderedProminent) } else { button.buttonStyle(.bordered) }
    }

    /// The only export offered is plain "Export" while the build is known to be current; otherwise it names its build.
    private func title(for action: ExportFlow.Action, isPrimary: Bool) -> String {
        switch action {
        case .rebuildAndExport: StoreCopy.exportRebuildLabel
        case .export: model.flow.claimsUpToDate || model.flow.freshness == .checking
            ? String(localized: "Export") : StoreCopy.exportBuildButton(number: model.flow.build?.number)
        }
    }

    private func symbol(for action: ExportFlow.Action) -> String {
        action == .rebuildAndExport ? "hammer" : "square.and.arrow.up"
    }

    @ViewBuilder
    private func handoffButtons(for file: URL) -> some View {
        Button {
            handoff.openMenuPresented(presenter.present(url: file, name: app.name, from: anchor))
        } label: {
            Label(StoreCopy.openInLabel(store), systemImage: "arrow.up.forward.app").frame(maxWidth: .infinity)  // l10n: StoreCopy
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .background(MenuAnchor(view: anchor))
        Button { isSavingToFiles = true } label: {
            Label("Save to Files", systemImage: "folder").frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        if let message = handoff.message {
            Text(message)  // l10n: ExportFlow, ExportHandoff
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
