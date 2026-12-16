#if DEBUG
import EditRunKit
import Runestone
import UIKit

/// The pane's own behaviour on the real project screen, with real taps and the real keyboard (the script answers the
/// `hid` marker through idb): a failed preview's errors lead to their line, the iPhone's sheet makes way for another
/// sheet and returns as it was, and typing leaves the cursor and the preview in view.
extension PreviewE2E {
    /// Less preview than this above the keyboard can't show what an edit did. It was 87 pt before the pane answered to it.
    private static let minimumTypingPreview: CGFloat = 130
    /// The cursor alone in view isn't editing: the lines around it have to show too.
    private static let minimumTypingLines: CGFloat = 4
    /// A sheet that settles again lands within this of where it was: its springs end on fractions of a point.
    private static let sheetTolerance: CGFloat = 2
    private static let transition: Duration = .seconds(2)

    typealias Checker = (_ name: String, _ pass: Bool, _ detail: String) -> Void

    /// What the checks look at on the live screen.
    @MainActor struct PaneScreen {
        let launcher: GuestLauncher
        let model: ProjectEditorModel
        let driver: PreviewDriver<PreviewBuild>

        var container: UIView? {
            guard let view = launcher.guestController?.viewIfLoaded, view.window != nil else { return nil }
            return launcher.guestController?.parent?.viewIfLoaded
        }
        var window: UIWindow? {
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        }
        /// The preview's frame in the window; nil while it isn't on screen.
        var preview: CGRect? { container.map { $0.convert($0.bounds, to: nil) } }
        var editor: TextView? { window.flatMap { Self.find(TextView.self, in: $0) } }
        /// The top of the sheet, with or without a guest in it.
        var sheetTop: CGFloat? {
            window?.rootViewController?.presentedViewController?.viewIfLoaded.map { $0.convert($0.bounds, to: nil).minY }
        }
        var caret: CGRect? {
            guard let editor, let range = editor.selectedTextRange else { return nil }
            return editor.convert(editor.caretRect(for: range.end), to: nil)
        }

        var presentedCount: Int {
            sequence(first: window?.rootViewController, next: { $0?.presentedViewController }).prefix { $0 != nil }.count - 1
        }
        var presented: UIView? { window?.rootViewController?.presentedViewController?.viewIfLoaded }

        static func firstResponder(in view: UIView) -> UIView? {
            view.isFirstResponder ? view : view.subviews.lazy.compactMap(firstResponder).first
        }

        // idb lists neither a bar's buttons nor a field's placeholder, so these are found from inside.
        private var barItems: [UIBarButtonItem] {
            window.flatMap { Self.find(UINavigationBar.self, in: $0) }?.topItem?.trailingItemGroups.flatMap(\.barButtonItems) ?? []
        }
        var toolbarLabels: [String] { barItems.map { $0.accessibilityLabel ?? $0.title ?? "?" } }
        func toolbarButton(_ label: String) -> CGRect? {
            guard let window else { return nil }
            return barItems.first { $0.accessibilityLabel == label || $0.title == label }?.frame(in: window)
        }

        static func find<V: UIView>(_ type: V.Type, in view: UIView) -> V? {
            (view as? V) ?? view.subviews.lazy.compactMap { find(type, in: $0) }.first
        }
    }

    private static func tap(_ frame: CGRect) -> String { "tap \(Int(frame.midX)) \(Int(frame.midY))" }

    /// Has the script run these idb commands, or `tap-label <text>`: a tap on the first element whose label has the text.
    private func hid(_ commands: String...) async {
        mark("hid", commands.joined(separator: "\n") + "\n")
        _ = await Self.wait(60) { !FileManager.default.fileExists(atPath: output.appendingPathComponent("hid").path) }
        try? await Task.sleep(for: Self.transition)
    }

    /// Every check. The pane is open, live and unpaused before and after.
    func checkPaneUI(_ screen: PaneScreen, inSheet: Bool, check: Checker) async {
        guard screen.launcher.runtime.kind == .embedded else { return }
        await checkErrorNavigation(screen, inSheet: inSheet, check: check)
        await checkResizedUnderAgent(screen, check: check)
        guard inSheet else { return }
        await checkTyping(screen, check: check)
        await checkMakesWay(screen, check: check)
    }

    /// The preview caught up with the source: no build under way and the newest guest has drawn.
    private func settle(_ screen: PaneScreen) async -> Bool {
        _ = await Self.wait(5) { screen.driver.state.build != nil }
        return await Self.wait(90) {
            let pane = screen.driver.state.pane
            return screen.driver.state.build == nil && pane?.isDebouncing == false && (pane?.problem != nil || pane?.guest?.hasDrawn == true)
        }
    }

    // MARK: Errors

    private func checkErrorNavigation(_ screen: PaneScreen, inSheet: Bool, check: Checker) async {
        let good = screen.model.selectedText
        let broken = good + "\nlet firstMistake: Int = \"one\"\nlet secondMistake: Int = \"two\"\n"
        let lines = broken.components(separatedBy: "\n")
        let line = lines.firstIndex { $0.contains("secondMistake") } ?? 0
        screen.model.textChanged(broken, in: Self.file)
        check("errors: the refresh fails", await settle(screen) && screen.driver.state.pane?.failureNotice != nil,
              screen.driver.state.notice ?? "no notice")
        check("errors: the last good preview is still on screen", screen.container != nil, "")
        await hid("tap-label Preview errors")
        await shoot("shot-errors-listed")
        await hid("tap-label \(Self.file), line \(line + 1)")
        await shoot("shot-error-tapped")
        check("errors: tapping one jumps to its line", screen.model.jump?.lineIndex == line && screen.model.jump?.file == Self.file,
              "jumped to \(screen.model.jump.map { "\($0.file):\($0.lineIndex + 1)" } ?? "nothing"), wanted \(Self.file):\(line + 1)")
        if let caret = screen.caret, let editor = screen.editor {
            let bottom = min(screen.sheetTop ?? .infinity, editor.convert(editor.bounds, to: nil).maxY)
            check("errors: that line is in view\(inSheet ? ", above the sheet" : "")", caret.maxY <= bottom && caret.minY >= editor.convert(editor.bounds, to: nil).minY,
                  "cursor \(Int(caret.minY))–\(Int(caret.maxY)), editor's visible bottom \(Int(bottom))")
        }
        // An error's jump leaves the keyboard up, and the checks after this one start without it.
        _ = screen.editor?.resignFirstResponder()
        screen.model.textChanged(good, in: Self.file)
        check("errors: the fix brings a good preview back", await settle(screen) && screen.driver.state.pane?.problem == nil, "")
    }

    // MARK: Keyboard

    private func checkTyping(_ screen: PaneScreen, check: Checker) async {
        let before = screen.model.selectedText
        guard let sheetTop = screen.sheetTop, let editor = screen.editor, let window = screen.window else {
            return check("typing: the sheet and the editor are there", false, "")
        }
        var keyboardTop: CGFloat?
        let token = NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) {
            keyboardTop = ($0.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue.minY
        }
        defer { NotificationCenter.default.removeObserver(token) }
        await hid("tap \(Int(window.bounds.midX)) \(Int(sheetTop - 40))")
        check("typing: a tap in the editor above the sheet brings up the keyboard", keyboardTop != nil && editor.isEditing,
              "keyboard from \(keyboardTop.map { "\(Int($0))" } ?? "nowhere"), editing \(editor.isEditing), same editor \(screen.editor === editor), sheet \(Int(sheetTop)) → \(screen.sheetTop.map { "\(Int($0))" } ?? "-"), hit \(window.hitTest(CGPoint(x: window.bounds.midX, y: sheetTop - 40), with: nil).map { "\(type(of: $0))" } ?? "-")")
        guard let keyboardTop else { return await shoot("shot-typing-failed") }
        func look(_ label: String) {
            let top = screen.sheetTop ?? 0, editorTop = editor.convert(editor.bounds, to: nil).minY
            let visible = screen.preview.map { max(0, min($0.maxY, keyboardTop) - $0.minY) } ?? 0
            check("typing, \(label): the preview stays in view", visible >= Self.minimumTypingPreview, "\(Int(visible)) pt above the keyboard")
            let lineHeight = screen.caret?.height ?? 20
            check("typing, \(label): so do the lines around the cursor", top - editorTop >= Self.minimumTypingLines * lineHeight,
                  "\(Int(top - editorTop)) pt of editor")
            let caret = screen.caret
            check("typing, \(label): the cursor is above the sheet", caret.map { $0.maxY <= top && $0.minY >= editorTop } ?? false,
                  "cursor \(caret.map { "\(Int($0.minY))–\(Int($0.maxY))" } ?? "none"), editor from \(Int(editorTop)), sheet from \(Int(top))")
        }
        look("keyboard up")
        await shoot("shot-typing")
        // Comments, from the end of the tapped line, so the lines don't break the build that follows them.
        let text = editor.text as NSString, line = text.lineRange(for: NSRange(location: editor.selectedRange.location, length: 0))
        let hasNewline = line.length > 0 && text.character(at: NSMaxRange(line) - 1) == 10
        editor.selectedRange = NSRange(location: NSMaxRange(line) - (hasNewline ? 1 : 0), length: 0)
        for _ in 1...6 { editor.insertText("\n// typed") }
        try? await Task.sleep(for: Self.transition)
        // The refresh they start swaps the guest.
        _ = await settle(screen)
        look("after six more lines")
        await shoot("shot-typing-refreshed")
        _ = editor.resignFirstResponder()
        try? await Task.sleep(for: Self.transition)
        check("typing: with the keyboard gone the sheet is back where it was", abs((screen.sheetTop ?? 0) - sheetTop) <= Self.sheetTolerance,
              "top \(Int(screen.sheetTop ?? 0)), was \(Int(sheetTop))")
        screen.model.textChanged(before, in: Self.file)
        _ = await settle(screen)
    }

    // MARK: Other sheets

    private func checkMakesWay(_ screen: PaneScreen, check: Checker) async {
        let before = screen.model.selectedText
        screen.model.textChanged(before + "\n#Preview(\"Second\") { Color.orange }\n", in: Self.file)
        _ = await settle(screen)
        guard let second = screen.driver.file?.previews.last, let window = screen.window, let medium = screen.sheetTop else {
            return check("another sheet: the pane is there to hide", false, "")
        }
        screen.driver.pick(second)
        _ = await settle(screen)
        screen.driver.pause()
        // The sheet's grabber, dragged to the top.
        await hid("swipe \(Int(window.bounds.midX)) \(Int(medium + 8)) \(Int(window.bounds.midX)) 90 --duration 0.4")
        let large = screen.sheetTop ?? 0
        check("another sheet: the preview's sheet is at its large size first", large < medium - 100, "top \(Int(large)), medium \(Int(medium))")

        for (name, setsAgent, setWanted) in [("the agent's", true, { harness.agentSheetWanted = $0 }), ("the Notes", false, { harness.notesSheetWanted = $0 })] as [(String, Bool, (Bool) -> Void)] {
            let guest = screen.launcher.guestController, launches = screen.launcher.previewLaunchCount
            setWanted(true)
            check("\(name) sheet: the preview's sheet makes way", await Self.wait(10) { screen.container == nil }, "")
            try? await Task.sleep(for: Self.transition)
            await shoot("shot-over-\(name == "the Notes" ? "notes" : "agent")")
            let presented = screen.window?.rootViewController.map { root in sequence(first: root, next: \.presentedViewController).contains { $0 !== root } } ?? false
            check("\(name) sheet: it is up, and the preview is kept", presented && screen.driver.isOpen, "a sheet \(presented), open \(screen.driver.isOpen)")
            if setsAgent { await checkTypingInChat(screen, check: check) }
            setWanted(false)
            check("\(name) sheet: the preview's sheet comes back", await Self.wait(15) { screen.container != nil }, "open \(screen.driver.isOpen)")
            try? await Task.sleep(for: Self.transition)
            let pane = screen.driver.state.pane
            check("\(name) sheet: on the same preview", pane?.target?.index == second.index, "\(String(describing: pane?.target))")
            check("\(name) sheet: still paused", pane?.pause == .user, "\(String(describing: pane?.pause))")
            check("\(name) sheet: at the size it had", screen.sheetTop.map { abs($0 - large) <= Self.sheetTolerance } ?? false,
                  "top \(screen.sheetTop.map { "\(Int($0))" } ?? "-"), was \(Int(large))")
            check("\(name) sheet: with the same running guest", guest != nil && screen.launcher.guestController === guest
                  && screen.launcher.previewLaunchCount == launches, "\(screen.launcher.previewLaunchCount - launches) launches")
        }
        await shoot("shot-returned")
        await checkToggleOverAgent(screen, check: check)

        // As the checks that follow expect it: medium, unpaused, on the first preview.
        if let top = screen.sheetTop { await hid("swipe \(Int(window.bounds.midX)) \(Int(top + 8)) \(Int(window.bounds.midX)) \(Int(medium)) --duration 0.6") }
        screen.driver.resume()
        screen.model.textChanged(before, in: Self.file)
        _ = await settle(screen)
        await checkAgentButtonOverPreview(screen, check: check)
    }

    /// The keyboard is the chat's: a large preview that made way for the chat must not put it away.
    private func checkTypingInChat(_ screen: PaneScreen, check: Checker) async {
        guard let composer = screen.presented.flatMap({ PaneScreen.find(UITextView.self, in: $0) }) else {
            return check("the agent's sheet: its chat field is there", false, "")
        }
        await hid(Self.tap(composer.convert(composer.bounds, to: nil)))
        await hid("text hello")
        func typed() -> String? {
            (screen.presented.flatMap(PaneScreen.firstResponder) as? UITextInput).flatMap { input in
                input.textRange(from: input.beginningOfDocument, to: input.endOfDocument).flatMap(input.text(in:))
            }
        }
        // The last keys can land after idb returns.
        let isTyped = await Self.wait(5) { typed()?.lowercased().contains("hello") == true }
        check("the agent's sheet: its chat takes typing over a large preview", isTyped, "typed \(typed() ?? "nothing, no field has the keyboard")")
        await shoot("shot-agent-typing")
        screen.presented.flatMap(PaneScreen.firstResponder)?.resignFirstResponder()
    }

    /// The toolbar can be tapped over the agent's medium sheet.
    private func checkToggleOverAgent(_ screen: PaneScreen, check: Checker) async {
        harness.agentSheetWanted = true
        _ = await Self.wait(10) { screen.container == nil }
        try? await Task.sleep(for: Self.transition)
        guard let button = screen.toolbarButton("Show Preview") else {
            return check("the agent's sheet: Show Preview is in the toolbar", false, "\(screen.toolbarLabels)")
        }
        await hid(Self.tap(button))
        check("the agent's sheet: Show Preview brings the preview up in its place", await Self.wait(10) { screen.container != nil }, "open \(screen.driver.isOpen)")
        harness.agentSheetWanted = false
        try? await Task.sleep(for: Self.transition)
        check("the agent's sheet: and it stays", screen.container != nil, "")
    }

    /// The toolbar's own Agent button, tapped twice in a row over the preview's medium sheet (a compact window hosts the pane
    /// as a sheet): the agent's sheet is up at once, not after the wait for what is presented. Unlike `agentSheetWanted`,
    /// this goes through the button's own path.
    private func checkAgentButtonOverPreview(_ screen: PaneScreen, check: Checker) async {
        guard screen.container != nil, let label = screen.toolbarLabels.first(where: { $0.hasPrefix("Agent") }),
              let button = screen.toolbarButton(label) else {
            return check("the Agent button over the preview: it is in the toolbar", false, "\(screen.toolbarLabels), pane \(screen.container != nil)")
        }
        await hid(Self.tap(button), Self.tap(button))
        // `hid` has waited `transition` (two seconds); the sheet of the pane must be gone by then, not five seconds on.
        check("the Agent button over the preview: the preview's sheet makes way", screen.container == nil, "")
        await shoot("shot-agent-button")
        check("the Agent button over the preview: the agent's sheet is up", screen.presentedCount >= 1 && screen.container == nil,
              "\(screen.presentedCount) presented")
        // Closes the agent's sheet the way the other checks do; the flag has to be seen true before it is false.
        harness.agentSheetWanted = true
        try? await Task.sleep(for: .milliseconds(300))
        harness.agentSheetWanted = false
        check("the Agent button over the preview: the preview comes back", await Self.wait(15) { screen.container != nil }, "")
        try? await Task.sleep(for: Self.transition)
    }

    /// The window narrows and widens again while the agent's sheet is up, all inside the wait for that sheet.
    private func checkResizedUnderAgent(_ screen: PaneScreen, check: Checker) async {
        let own = harness.sizeClass
        harness.sizeClass = .regular
        try? await Task.sleep(for: Self.transition)
        harness.agentSheetWanted = true
        try? await Task.sleep(for: Self.transition)
        harness.sizeClass = .compact
        try? await Task.sleep(for: .seconds(1))
        harness.sizeClass = .regular
        // Past the end of any wait that the narrow window started.
        try? await Task.sleep(for: PresentationIdle.pauseLength * 250)
        check("resized under the agent's sheet: the preview is in its column", screen.container != nil, "open \(screen.driver.isOpen)")
        harness.agentSheetWanted = false
        try? await Task.sleep(for: Self.transition)
        harness.sizeClass = own
        check("resized back: the preview is there", await Self.wait(3) { screen.container != nil }, "")
        try? await Task.sleep(for: Self.transition)
        let sheets = screen.presentedCount, wanted = own == .compact ? 1 : 0
        check("resized back: nothing else is up", sheets == wanted, "\(sheets) presented, wanted \(wanted)")
    }
}
#endif
