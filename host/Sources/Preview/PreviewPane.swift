import EditRunKit
import SwiftUI

/// The preview of the open file: a trailing column at regular width and a sheet at compact width (`.inspector`), with
/// the preview menu and the pause toggle.
struct PreviewPane: View {
    let driver: PreviewDriver<PreviewBuild>
    let launcher: GuestLauncher
    let projectID: UUID
    /// Covers the guest from a refresh's launch until the new guest has drawn.
    let still: PreviewStillModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .background(Color(.secondarySystemBackground))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                previewMenu
                Spacer()
                if driver.state.build != nil { ProgressView().controlSize(.small) }
                pauseToggle
            }
            // Why the preview isn't what the source says: a failed build (the last good one still runs), or a pause.
            if let notice = driver.state.notice {
                let isFailure = notice == driver.state.pane?.failureNotice
                Label(notice, systemImage: isFailure ? "exclamationmark.triangle.fill" : "pause.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .symbolRenderingMode(.multicolor)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private var pauseToggle: some View {
        let isPaused = driver.state.pane?.pause != nil
        return Button(isPaused ? "Resume Preview" : "Pause Preview", systemImage: isPaused ? "play.fill" : "pause.fill") {
            if isPaused { driver.resume() } else { driver.pause() }
        }
        .labelStyle(.iconOnly)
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
            GuestContainer(guest: guest).overlay { PreviewStillCover(model: still) }
        } else {
            placeholder.overlay { PreviewStillCover(model: still) }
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
            } else if driver.state.isAgentWorking {
                Text("The preview comes back when the agent is done.")
            } else if driver.state.build != nil {
                ProgressView("Building preview…")
            } else if case .buildFailed(let summary)? = pane?.problem {
                Text(summary)
                Button("Try Again") { driver.retry() }
            } else if case .ended? = pane?.problem {
                Text("The preview stopped.")
                Button("Try Again") { driver.retry() }
            } else if pane?.target == nil {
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
///
/// The driver opens when the pane's content appears, not when the toggle flips: a presentation that never comes up (an
/// iPhone's inspector is a sheet, and iOS shows none over the agent's) must not stop the app or build for nothing.
struct PreviewPresentation: ViewModifier {
    @Binding var isPresented: Bool
    let model: ProjectEditorModel
    let builder: any ProjectBuilding
    let launcher: GuestLauncher
    let crashMarker: PreviewCrashMarker
    /// An agent works in this project or another (`AgentChatRegistry.holdsPreview`).
    let isAgentWorking: Bool
    /// Told of the driver once it exists (a scenario reads the pane's state from it).
    var onDriverMade: (PreviewDriver<PreviewBuild>) -> Void = { _ in }
    /// Another sheet is up. An iPhone's pane is a sheet too, and iOS won't show it over that one.
    var isOtherSheetShown = false

    @State private var driver: PreviewDriver<PreviewBuild>?
    @State private var detent: PresentationDetent = .medium
    /// The pane's content is on screen. It leaves and returns when the pane moves between the column and the sheet.
    @State private var isPaneOnScreen = false
    /// The driver has the pane open: set when the content first appears, until the pane is dismissed.
    @State private var isOpen = false

    func body(content: Content) -> some View {
        content
            .inspector(isPresented: $isPresented) {
                if let driver {
                    PreviewPane(driver: driver, launcher: launcher, projectID: model.project.id, still: stillModel)
                        .onAppear { isPaneOnScreen = true }
                        .onDisappear { isPaneOnScreen = false }
                        .inspectorColumnWidth(min: 280, ideal: 380, max: 560)
                        .presentationDetents([.medium, .large], selection: $detent)
                        .presentationBackgroundInteraction(.enabled)
                }
            }
            // Read here, not in the content's closure: that one can still hold the toggle's old value as the pane appears.
            .onChange(of: isPresented) { _, shown in if shown { openIfShown() } else { close() } }
            .onChange(of: isPaneOnScreen) { openIfShown() }
            // The pane was asked for while another sheet was up and never came: present it again once that sheet is gone.
            .onChange(of: isOtherSheetShown) { _, shown in
                guard !shown, isPresented, !isPaneOnScreen else { return }
                Task {
                    isPresented = false
                    try? await Task.sleep(for: .milliseconds(600))
                    isPresented = true
                }
            }
            .onChange(of: editorState) { _, now in driver?.follow(now, file: currentFile) }
            // The picture of the old preview is taken while the refresh compiles, and covers until the new guest draws.
            // The launcher sends the cover the rest: a launch, its first frame, its end.
            .onChange(of: driver?.state.build != nil) { _, isBuilding in stillModel.send(isBuilding ? .buildStarted : .buildEnded) }
            // Before the pane can be shown: the sheet reads its detents from the content it has when it comes up.
            .onAppear {
                driver = driver ?? makeDriver()
                // Changes made while a cover hid the screen may never have reached `onChange`.
                driver?.follow(editorState, file: currentFile)
                openIfShown()
            }
            // The agent's app check covers the screen during its turn. The pane outlives it, for the refresh at the end
            // and for its pause. The user's own launches have closed it already.
            .onDisappear { if !launcher.wantsCover { close() } }
    }

    private func currentFile() -> PreviewFile? {
        model.selectedFile.map { PreviewFile(path: $0, source: model.selectedText) }
    }

    private var editorState: PreviewEditorState {
        PreviewEditorState(path: model.selectedFile, revision: model.sourceRevision, isAgentWorking: isAgentWorking)
    }

    /// Opens the driver once the pane is both wanted and on screen.
    private func openIfShown() {
        guard isPresented, isPaneOnScreen, !isOpen, let preview = driver ?? makeDriver() else { return }
        driver = preview
        isOpen = true
        // Opening the pane stops the running app, preview or no preview. Only now that the pane is on screen: a pane that
        // never comes up must leave the app alone. Closing stops the preview alone (the guest left may be the app).
        // Not while the agent works: the guest may be its check or its tests. The refresh after its turn replaces it.
        if launcher.runningProjectID != nil, !isAgentWorking { launcher.stop() }
        preview.open(currentFile())
    }

    private var stillModel: PreviewStillModel { launcher.previewCover }

    private func close() {
        isOpen = false
        driver?.close()
        stillModel.send(.guestEnded)
    }

    private func makeDriver() -> PreviewDriver<PreviewBuild>? {
        guard let preview = builder.makePreviewBuilder(projectID: model.project.id) else { return nil }
        let driver = PreviewDriver(builder: preview, launcher: GuestPreviewLauncher(launcher: launcher),
                                   crashMarker: crashMarker, save: { model.flush() })
        // A driver made in the middle of an agent's turn waits for its end like any other.
        driver.follow(editorState, file: currentFile)
        // Run, tests and the user's other full-screen launches announce before they build and before they launch. The pane
        // goes too: it doesn't sit there closed while the build runs, and coming back to the editor doesn't reopen it over
        // the app.
        let shown = $isPresented, opened = $isOpen
        launcher.appTakeover.register(driver, isOpen: \.isOpen) { driver in
            driver.appTookOver()
            shown.wrappedValue = false
            opened.wrappedValue = false
        }
        onDriverMade(driver)
        return driver
    }
}

/// The editor toolbar's switch for the pane.
struct PreviewToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Button(isOn ? "Hide Preview" : "Show Preview", systemImage: isOn ? "eye.fill" : "eye") { isOn.toggle() }
    }
}
