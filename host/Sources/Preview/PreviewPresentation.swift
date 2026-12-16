import EditRunKit
import SwiftUI
import UIKit

/// Owns one project's preview driver and shows its pane: an inspector column at regular width, a sheet at compact. Its own
/// modifier keeps the editor's `body` quick to type-check.
///
/// The driver opens when the pane's content appears, not when the toggle flips: a presentation that never comes up (iOS
/// drops a sheet that starts while another is still there) must not stop the app or build for nothing.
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
    /// Another sheet or alert of the screen is up. An iPhone's pane is a sheet too, and makes way for it.
    var isOtherSheetShown = false
    let sheet: PreviewSheetModel

    @State private var driver: PreviewDriver<PreviewBuild>?
    /// The pane's content is on screen, in the column or in the sheet. Moving between them, one comes before the other goes.
    @State private var isColumnOnScreen = false
    @State private var isSheetOnScreen = false
    /// The driver has the pane open: set when the content first appears, until the pane is dismissed.
    @State private var isOpen = false
    /// Where the pane is shown, and whether another sheet holds it back.
    @State private var placement = PreviewPlacement(isPresentingAnything: { Self.isPresentingAnything })
    @State private var errorMarks = PreviewErrorMarks()
    @Environment(\.horizontalSizeClass) private var widthClass

    private var isSheet: Bool { widthClass == .compact }
    private var isPaneOnScreen: Bool {
        switch placement.place {
        case .column: isColumnOnScreen
        case .sheet: isSheetOnScreen
        case nil: false
        }
    }
    private var presentation: PreviewPanePresentation {
        PreviewPanePresentation().wanting(isPresented).hosted(inSheet: isSheet).besideOther(isOtherSheetShown || placement.isBehindOther)
    }

    func body(content: Content) -> some View {
        content
            .environment(\.horizontalSizeClass, widthClass)
            .inspector(isPresented: presented(in: .column)) {
                pane(in: .column, isOnScreen: $isColumnOnScreen).inspectorColumnWidth(min: 280, ideal: 380, max: 560)
            }
            // An inspector turns into a sheet as the width becomes compact, closed or not: an empty one, under the pane's own.
            .environment(\.horizontalSizeClass, .regular)
            .sheet(isPresented: presented(in: .sheet)) {
                pane(in: .sheet, isOnScreen: $isSheetOnScreen)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { sheet.sheetMoved(top: $0) }
                    .presentationDetents(sheet.detents, selection: Bindable(sheet).detent)
                    .presentationBackgroundInteraction(.enabled)
                    .presentationDragIndicator(.visible)
            }
            // Read here, not in the content's closure: that one can still hold the toggle's old value as the pane appears.
            .onChange(of: isPresented) { _, shown in
                sheetChanged()
                if shown { openIfShown() } else { close() }
            }
            .onChange(of: isPaneOnScreen) { paneMoved() }
            .onChange(of: placement.place) { paneMoved() }
            .onChange(of: isSheet) { _, isCompact in placement.widthChanged(isCompact: isCompact) }
            .onChange(of: presentation.isHidden) { _, isHidden in
                sheetChanged()
                if isHidden { driver?.hidden() } else { returnIfShown() }
            }
            .onChange(of: isOtherSheetShown, initial: true) { _, isShown in placement.otherChanged(isShown: isShown) }
            .onChange(of: editorState) { _, now in driver?.follow(now, file: currentFile) }
            // The picture of the old preview is taken while the refresh compiles, and covers until the new guest draws.
            // The launcher sends the cover the rest: a launch, its first frame, its end.
            .onChange(of: driver?.state.build != nil) { _, isBuilding in stillModel.send(isBuilding ? .buildStarted : .buildEnded) }
            // The line an error led to stays marked until a build no longer reports it.
            .onChange(of: driver?.state.display) { _, display in
                let (marks, gone) = errorMarks.after(display)
                errorMarks = marks
                if !gone.isEmpty { model.removeHighlights(of: gone) }
            }
            .onReceive(Self.keyboardChanges) { sheet.keyboardChanged($0) }
            .onReceive(Self.keyboardEnds) { _ in sheet.keyboardHidden() }
            .onChange(of: sheet.layout.endsTyping) { _, ends in if ends { Self.endEditing() } }
            // Before the pane can be shown: the sheet reads its detents from the content it has when it comes up.
            .onAppear {
                placement.appeared(isCompact: isSheet)
                driver = driver ?? makeDriver()
                // Changes made while a cover hid the screen may never have reached `onChange`.
                driver?.follow(editorState, file: currentFile)
                openIfShown()
            }
            // The agent's app check covers the screen during its turn. The pane outlives it, for the refresh at the end
            // and for its pause. The user's own launches have closed it already.
            .onDisappear { if !launcher.wantsCover { close() } }
    }

    /// Empty in the place that isn't in use: a closed inspector builds its content too, and that pane would take the guest.
    @ViewBuilder private func pane(in place: PreviewPlacement.Place, isOnScreen: Binding<Bool>) -> some View {
        if let driver, placement.place == place {
            PreviewPane(driver: driver, launcher: launcher, projectID: model.project.id, still: stillModel, isSheet: isSheet,
                        onSelectError: showError)
                .onAppear { isOnScreen.wrappedValue = true }
                .onDisappear { isOnScreen.wrappedValue = false }
        }
    }

    /// The pane in one of its two places. `.inspector` would make the sheet itself at compact width, but that sheet takes
    /// its detents only as it comes up: it can't shrink for the keyboard, and it returns from the column large.
    ///
    /// A place the pane has left reports its dismissal late; only the current one's is the user closing the pane.
    private func presented(in place: PreviewPlacement.Place) -> Binding<Bool> {
        Binding(get: { presentation.isPresented && placement.place == place && isSheet == (place == .sheet) },
                set: { if !$0, placement.place == place { isPresented = presentation.dismissed().isWanted } })
    }

    // MARK: Keyboard

    private static let keyboardChanges = NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)
    private static let keyboardEnds = NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)

    private static func endEditing() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func showError(_ error: Diagnostic) {
        sheet.revealEditor()
        model.open(error)
    }

    // MARK: Making way for other sheets

    private static var isPresentingAnything: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController?.presentedViewController }.isEmpty == false
    }

    /// Tells the sheet's model what became of the sheet. Not from its content leaving the screen alone: that comes after the
    /// keyboard of the sheet that took its place.
    private func sheetChanged() {
        if !isPresented || placement.place != .sheet {
            sheet.sheetClosed()
        } else if isSheetOnScreen, !presentation.isHidden {
            sheet.sheetShown()
        } else {
            sheet.sheetHidden()
        }
    }

    private func paneMoved() {
        sheetChanged()
        openIfShown()
        returnIfShown()
    }

    /// Only once it is on screen again: a guest starts when its view does.
    private func returnIfShown() {
        if isPaneOnScreen, !presentation.isHidden { driver?.returned() }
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

/// The editor toolbar's switch for the pane. Off while the pane waits behind another sheet: it can't be seen.
struct PreviewToggle: View {
    let isOn: Bool
    let toggle: () -> Void

    var body: some View {
        Button(isOn ? "Hide Preview" : "Show Preview", systemImage: isOn ? "eye.fill" : "eye", action: toggle)
    }
}
