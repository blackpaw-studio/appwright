#if DEBUG
import EditRunKit
import SwiftUI
import UIKit

/// `--pane`'s screen: the app's own project screen, so the toggle, the inspector and the pane are the shipping ones.
struct PreviewE2EPaneHost: View {
    let harness: PreviewE2EHarness

    var body: some View {
        if let env = harness.paneEnvironment, let id = harness.paneProjectID {
            NavigationStack { ProjectScreen(id: id, env: env) }
                .transformEnvironment(\.horizontalSizeClass) { if let forced = harness.sizeClass { $0 = forced } }
        } else {
            Color(.secondarySystemBackground).ignoresSafeArea()
        }
    }
}

/// Opens the pane on the project's first preview, as the toggle would.
struct PanePreviewScenario: ScriptedScenario {
    let openProjectID: UUID? = nil
    var opensPreview: Bool { true }

    /// The sample's Gallery.swift is open, so its previews are the pane's.
    func drive(_ model: ProjectEditorModel, showStatus: @escaping () -> Void) async { model.select(PreviewE2E.file) }

    static func fromLaunchArguments(_ args: [String]) -> PanePreviewScenario? {
        PreviewE2E.fromLaunchArguments(args)?.mode == .pane ? PanePreviewScenario() : nil
    }
}

/// The pane scenario. The preview moves between the inspector column and the sheet while the guest runs, and it must
/// keep filling its container, stay the same guest, and keep following the host's appearance.
extension PreviewE2E {
    /// Smallest container that counts as a real pane: a guest squeezed to nothing would also "fill" it.
    private static let minimumPaneSide: CGFloat = 150

    /// The sample cut down to the one preview that reports its layout and scheme.
    private static func layoutOnly(_ gallery: String) -> String {
        let lines = gallery.split(separator: "\n", omittingEmptySubsequences: false)
        guard let start = lines.firstIndex(where: { $0.hasPrefix("/// The whole scene's size") }) else { return gallery }
        return (lines.prefix(3) + lines[start...]).joined(separator: "\n")
    }

    func runPane(_ launcher: GuestLauncher) async throws {
        let isEmbedded = launcher.runtime.kind == .embedded
        let workspace = try PreviewE2EWorkspace()
        try workspace.write(Self.layoutOnly(try workspace.text(of: Self.file)), to: Self.file)
        var checks: [Check] = []
        func check(_ name: String, _ pass: Bool, _ detail: String = "") { checks.append(Check(name: name, pass: pass, detail: detail)) }

        func guestView() -> UIView? { launcher.guestController?.viewIfLoaded.flatMap { $0.window == nil ? nil : $0 } }
        func container() -> UIViewController? { launcher.guestController?.parent }
        func hostedSize() -> CGSize? { guestView()?.bounds.size }
        func containerSize() -> CGSize? { container()?.viewIfLoaded?.bounds.size }
        /// In a sheet when the container, or something around it, was presented.
        func isInSheet() -> Bool {
            guard guestView() != nil else { return false }
            return sequence(first: container(), next: { $0?.parent }).contains { $0?.presentingViewController != nil }
        }
        func frameInWindow() -> CGRect? { container()?.viewIfLoaded.map { $0.convert($0.bounds, to: nil) } }
        func name(_ inSheet: Bool) -> String { inSheet ? "sheet" : "pane" }

        func checkSize(_ label: String) async {
            let fills = await Self.wait { hostedSize() != nil && hostedSize() == containerSize() && (containerSize().map { min($0.width, $0.height) >= Self.minimumPaneSide } ?? false) }
            check("\(label): the guest fills its container", fills, "guest \(hostedSize().map(Self.text) ?? "-"), container \(containerSize().map(Self.text) ?? "-")")
            guard isEmbedded else { return }
            func lastLayout() -> String? { Self.guestLog(launcher).split(separator: "\n").last { $0.contains("PREVIEW-E2E layout") }.map(String.init) }
            let reported = await Self.wait { containerSize().map { lastLayout()?.contains("layout \(Self.text($0)) ") == true } ?? false }
            check("\(label): the guest lays out to its container", reported, lastLayout() ?? "nothing printed")
        }

        func checkAppearance(_ label: String, _ scheme: String) async {
            guard isEmbedded else { return }
            mark("appearance", scheme + "\n")
            func lastScheme() -> String? { Self.guestLog(launcher).split(separator: "\n").last { $0.contains("PREVIEW-E2E scheme") }.map(String.init) }
            check("\(label): the guest follows the host to \(scheme)", await Self.wait { lastScheme()?.hasSuffix(scheme) == true }, lastScheme() ?? "nothing printed")
        }

        // The editor opens with its pane on, and the pane builds and shows the preview by itself.
        harness.paneEnvironment = EditorEnvironment.live(launcher: launcher, arguments: DebugLaunch.arguments)
        harness.paneProjectID = workspace.projectID
        let shown = await Self.wait(90) { guestView() != nil && launcher.previewProjectID == workspace.projectID }
        check("opening the pane builds and shows its preview", shown, "preview project \(String(describing: launcher.previewProjectID))")
        guard shown, let guest = launcher.guestController else { return write(checks) }
        check("a preview isn't the running app", launcher.runningProjectID == nil, "\(String(describing: launcher.runningProjectID))")

        let startsInSheet = isInSheet()
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        // The width class each hosting has, and the one that makes the other.
        let (start, other): (UserInterfaceSizeClass, UserInterfaceSizeClass) = startsInSheet ? (.compact, .regular) : (.regular, .compact)
        check("\(isPad ? "an iPad" : "an iPhone") starts in the \(isPad ? "pane" : "sheet")", startsInSheet == !isPad, name(startsInSheet))

        await checkAppearance("\(name(startsInSheet)), to normalise", "light")
        await checkSize(name(startsInSheet))
        await checkAppearance(name(startsInSheet), "dark")
        await shoot("shot-\(name(startsInSheet))-\(isPad ? "ipad" : "iphone")")

        // There and back: the guest is the same one, and still fills and follows the host.
        harness.sizeClass = other
        let moved = await Self.wait(20) { guestView() != nil && isInSheet() != startsInSheet }
        check("the width change moves the guest to the \(name(!startsInSheet))", moved, "in a sheet: \(isInSheet())")
        check("moving it keeps the same running guest", launcher.guestController === guest && launcher.previewProjectID == workspace.projectID, "")
        await checkSize(name(!startsInSheet))
        await checkAppearance(name(!startsInSheet), "light")
        await shoot("shot-\(name(!startsInSheet))-moved")

        harness.sizeClass = start
        let back = await Self.wait(20) { guestView() != nil && isInSheet() == startsInSheet }
        check("it comes back to the \(name(startsInSheet))", back, "in a sheet: \(isInSheet())")
        check("coming back keeps the same running guest", launcher.guestController === guest && launcher.previewProjectID == workspace.projectID, "")
        await checkSize("\(name(startsInSheet)) again")
        await checkAppearance("\(name(startsInSheet)) again", "dark")

        if startsInSheet { await probeKeyboard(launcher, frame: frameInWindow, guestView: guestView, check: check) }
        await checkAppearance("at the end, to restore the simulator", "light")
        write(checks)
    }

    /// Does the keyboard cover the medium sheet when typing in the editor? Records the numbers; it isn't a pass or fail.
    private func probeKeyboard(_ launcher: GuestLauncher, frame: () -> CGRect?, guestView: @escaping () -> UIView?,
                               check: (String, Bool, String) -> Void) async {
        guard let window = guestView()?.window, let before = frame() else { return check("keyboard: sheet found", false, "") }
        func isEditor(_ view: UIView) -> Bool { view is UITextInput && view.canBecomeFirstResponder && !view.isDescendant(of: guestView() ?? window) }
        func find(in view: UIView) -> UIView? { isEditor(view) ? view : view.subviews.lazy.compactMap(find(in:)).first }
        // The editor sits under the sheet, in the window's first controller's view.
        guard let editor = find(in: window.rootViewController?.view ?? window) else { return check("keyboard: editor found", false, "no text input") }
        var keyboard: CGRect?
        let token = NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) {
            keyboard = ($0.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
        }
        defer { NotificationCenter.default.removeObserver(token) }
        let focused = editor.becomeFirstResponder()
        _ = await Self.wait(5) { keyboard != nil }
        try? await Task.sleep(for: .seconds(1))
        await shoot("shot-sheet-keyboard")
        let after = frame() ?? before
        let top = keyboard?.minY ?? window.bounds.height
        // The part of the sheet's preview above the keyboard.
        let visible = max(0, min(after.maxY, top) - after.minY)
        check("keyboard (note, not a pass/fail): the editor takes focus", focused, "\(type(of: editor))")
        check("keyboard (note, not a pass/fail): medium sheet vs keyboard",
              true, "sheet \(Int(after.minY))–\(Int(after.maxY)) (was \(Int(before.minY))–\(Int(before.maxY))), keyboard top \(keyboard.map { String(Int($0.minY)) } ?? "none"), "
              + "\(Int(visible)) of \(Int(after.height)) pt of the preview stay above it")
        _ = editor.resignFirstResponder()
    }

    private func write(_ checks: [Check]) {
        struct Result: Encodable { let checks: [Check] }
        write(Result(checks: checks))
    }
}
#endif
