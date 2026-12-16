import EditRunKit
import SwiftUI

/// The preview of the open file: a trailing column at regular width and a sheet at compact width (`.inspector`), with
/// the preview menu and, for now, a Refresh button. Auto-refresh replaces the button in a later step.
struct PreviewPane: View {
    let driver: PreviewDriver<PreviewBuild>
    let launcher: GuestLauncher
    let projectID: UUID
    /// The editor's file as it is now.
    let currentFile: () -> PreviewFile?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .background(Color(.secondarySystemBackground))
    }

    private var header: some View {
        HStack(spacing: 12) {
            previewMenu
            Spacer()
            if driver.state.build != nil { ProgressView().controlSize(.small) }
            Button("Refresh", systemImage: "arrow.clockwise") { driver.edited(currentFile()) }
                .labelStyle(.iconOnly)
                .disabled(driver.file == nil)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    @ViewBuilder private var previewMenu: some View {
        let previews = driver.file?.previews ?? []
        let shown = driver.state.pane?.target?.index
        Menu {
            ForEach(previews, id: \.index) { block in
                Button(Self.title(of: block), systemImage: block.index == shown ? "checkmark" : "") { driver.pick(block) }
            }
        } label: {
            Label(shown.flatMap { index in previews.first { $0.index == index }.map(Self.title) } ?? "Preview",
                  systemImage: "eye")
        }
        .disabled(previews.isEmpty)
    }

    static func title(of block: PreviewBlock) -> String { block.name ?? "Preview \(block.index + 1)" }

    @ViewBuilder private var content: some View {
        if let guest = hostedGuest {
            GuestContainer(guest: guest)
        } else {
            placeholder
        }
    }

    /// The preview's guest, once it is running for this project.
    private var hostedGuest: UIViewController? {
        guard launcher.previewProjectID == projectID, launcher.presentation == .inline else { return nil }
        return launcher.guestController
    }

    @ViewBuilder private var placeholder: some View {
        let pane = driver.state.pane
        VStack(spacing: 12) {
            if pane?.pause == .afterCrash {
                Text("Previews are paused because the last preview build ended the app.")
                Button("Resume Previews") { driver.resume() }
            } else if case .buildFailed(let summary)? = pane?.problem {
                Text(summary)
                Button("Try Again") { driver.retry() }
            } else if case .ended? = pane?.problem {
                Text("The preview stopped.")
                Button("Try Again") { driver.retry() }
            } else if pane?.target == nil, driver.state.build == nil {
                Text("This file has no #Preview.")
            } else {
                ProgressView("Building preview…")
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.secondary)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Owns one project's preview driver and shows its pane in an inspector. Its own modifier keeps the editor's `body` quick
/// to type-check.
struct PreviewPresentation: ViewModifier {
    @Binding var isPresented: Bool
    let model: ProjectEditorModel
    let builder: any ProjectBuilding
    let launcher: GuestLauncher
    let crashMarker: PreviewCrashMarker

    @State private var driver: PreviewDriver<PreviewBuild>?
    @State private var detent: PresentationDetent = .medium

    func body(content: Content) -> some View {
        content
            .inspector(isPresented: $isPresented) {
                if let driver {
                    PreviewPane(driver: driver, launcher: launcher, projectID: model.project.id, currentFile: currentFile)
                        .inspectorColumnWidth(min: 280, ideal: 380, max: 560)
                        .presentationDetents([.medium, .large], selection: $detent)
                        .presentationBackgroundInteraction(.enabled)
                }
            }
            .onChange(of: isPresented) { _, shown in shown ? open() : driver?.close() }
            // Before the pane can be shown: the sheet reads its detents from the content it has when it comes up.
            .onAppear {
                driver = driver ?? makeDriver()
                if isPresented { open() }
            }
            .onDisappear { driver?.close() }
    }

    private func currentFile() -> PreviewFile? {
        model.selectedFile.map { PreviewFile(path: $0, source: model.selectedText) }
    }

    private func open() {
        guard let preview = driver ?? makeDriver() else { return }
        driver = preview
        preview.open(currentFile())
    }

    private func makeDriver() -> PreviewDriver<PreviewBuild>? {
        guard let preview = builder.makePreviewBuilder(projectID: model.project.id) else { return nil }
        return PreviewDriver(builder: preview, launcher: GuestPreviewLauncher(launcher: launcher), crashMarker: crashMarker,
                             save: { model.flush() })
    }
}

/// The editor toolbar's switch for the pane.
struct PreviewToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Button(isOn ? "Hide Preview" : "Show Preview", systemImage: isOn ? "eye.fill" : "eye") { isOn.toggle() }
    }
}
