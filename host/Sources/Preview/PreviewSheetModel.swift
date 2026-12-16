import EditRunKit
import SwiftUI
import UIKit

/// Where the iPhone's preview sheet stands against the editor and the keyboard. `PreviewSheetLayout` decides; this holds
/// what the screen measures. With the pane in a column (`isSheetShown` false) it changes nothing.
@MainActor @Observable
final class PreviewSheetModel {
    private(set) var layout = PreviewSheetLayout()
    /// The code editor's frame on screen.
    var editorFrame = CGRect.zero
    private(set) var isSheetShown = false
    /// The sheet's top at a size that leaves the editor in view. Kept while it is large: nothing of the editor shows then,
    /// and it has to be right as soon as the sheet comes down.
    private var sheetTop: CGFloat?
    private var typingHeight: CGFloat?

    /// The short size the sheet is leaving for another one. SwiftUI makes the sheet large when the size it has is taken
    /// off its list, so the old one stays on it until the sheet has moved.
    private var leaving: PresentationDetent?
    @ObservationIgnored private var settling: Task<Void, Never>?
    /// Longer than the sheet takes to move.
    private static let settleTime: Duration = .milliseconds(600)

    // MARK: For the sheet

    var detents: Set<PresentationDetent> { Set([shortDetent, .large] + (leaving.map { [$0] } ?? [])) }

    /// Set by the user's drag, and by SwiftUI as the sheet moves by itself: those are ignored.
    var detent: PresentationDetent {
        get { detent(for: layout.size) }
        set {
            guard leaving == nil else { return }
            layout = layout.chose(newValue == .large ? .large : newValue == .medium ? .medium : .typing)
        }
    }

    /// The size beside large: medium, or the one for typing.
    private var shortDetent: PresentationDetent { detent(for: layout.revealingEditor().size) }

    private func moving(_ change: () -> Void) {
        let before = shortDetent
        change()
        guard shortDetent != before else { return }
        leaving = before
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: Self.settleTime)
            if !Task.isCancelled { self?.leaving = nil }
        }
    }

    private func detent(for size: PreviewSheetLayout.Size) -> PresentationDetent {
        switch size {
        case .large: .large
        case .medium: .medium
        case .typing: typingHeight.map(PresentationDetent.height) ?? .medium
        }
    }

    // MARK: For the editor

    /// How much of the editor's bottom the sheet covers.
    private var editorInset: CGFloat {
        guard isSheetShown, let sheetTop else { return 0 }
        return PreviewSheetLayout.editorInset(editorBottom: editorFrame.maxY, sheetTop: sheetTop)
    }

    /// What the keyboard (the editor's frame ends above it) and the sheet leave of the editor. Nil before it is laid out.
    var visibleEditorHeight: CGFloat? { editorFrame.height > 0 ? editorFrame.height - editorInset : nil }

    /// The editor is about to show a line: a large sheet comes down to let it be seen.
    func revealEditor() { layout = layout.revealingEditor() }

    // MARK: What the screen reports

    func sheetShown() {
        isSheetShown = true
        layout = layout.shown()
    }

    /// It makes way for another sheet, and comes back at its size.
    func sheetHidden() {
        leaveScreen()
        layout = layout.hidden()
    }

    /// Closed, or a column now.
    func sheetClosed() {
        leaveScreen()
        layout = layout.closed()
    }

    private func leaveScreen() {
        isSheetShown = false
        sheetTop = nil
    }

    func sheetMoved(top: CGFloat) {
        if layout.size != .large { sheetTop = top }
    }

    /// The software keyboard is coming up or changing size. One that another process asked for types into the preview
    /// itself, which keeps the sheet's size.
    func keyboardChanged(_ notification: Notification) {
        let info = notification.userInfo
        guard info?[UIResponder.keyboardIsLocalUserInfoKey] as? Bool ?? true,
              let frame = (info?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue,
              let screenHeight = (notification.object as? UIScreen)?.bounds.height, frame.minY < screenHeight else { return }
        let height = PreviewSheetLayout.typingHeight(editorTop: editorFrame.minY, keyboardTop: frame.minY, screenBottom: screenHeight)
        moving {
            typingHeight = height.map { CGFloat($0) }
            layout = layout.typing(true)
        }
    }

    func keyboardHidden() { moving { layout = layout.typing(false) } }
}
