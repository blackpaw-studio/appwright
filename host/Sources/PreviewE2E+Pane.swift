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
    var previewWanted: Bool? { PreviewE2E.current?.harness.paneWanted }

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
    /// Layout rounds to the pixel: frames within this many points count as equal.
    private static let frameTolerance: CGFloat = 1

    private static func text(_ frame: CGRect) -> String { "\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))" }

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
            check("\(label): the guest follows the host to \(scheme)", await Self.wait(30) { lastScheme()?.hasSuffix(scheme) == true }, lastScheme() ?? "nothing printed")
        }

        // The editor opens with its pane on, and the pane builds and shows the preview by itself.
        harness.paneEnvironment = EditorEnvironment.live(launcher: launcher, arguments: DebugLaunch.arguments)
        harness.paneProjectID = workspace.projectID
        let shown = await Self.wait(90) { guestView() != nil && launcher.previewProjectID == workspace.projectID }
        check("opening the pane builds and shows its preview", shown, "preview project \(String(describing: launcher.previewProjectID))")
        guard shown, let guest = launcher.guestController else {
            await shoot("shot-pane-missing")
            return write(checks)
        }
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

        if startsInSheet { await probeKeyboard(launcher, frame: frameInWindow, guestView: guestView, check: check) }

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
        check("note: the sheet's height after the round trip", true, containerSize().map(Self.text) ?? "-")
        await checkSize("\(name(startsInSheet)) again")
        await checkAppearance("\(name(startsInSheet)) again", "dark")

        // Back to the simulator's light appearance for whatever runs next; the script answers the marker.
        mark("appearance", "light\n")
        _ = await Self.wait(30) { !FileManager.default.fileExists(atPath: output.appendingPathComponent("appearance").path) }
        // Closing the pane stops the preview: nothing watches an off-screen guest, so one left running that died unnoticed.
        harness.paneWanted = false
        let closed = await Self.wait(15) { launcher.previewProjectID == nil && launcher.guestController == nil }
        check("closing the pane stops its preview", closed, "preview \(String(describing: launcher.previewProjectID)), guest \(launcher.guestController == nil ? "gone" : "alive")")
        check("nothing runs after the pane closes", await Self.wait(15) { !launcher.runtime.isRunning }, "isRunning \(launcher.runtime.isRunning)")
        write(checks)
    }

    /// The height of an iPhone's portrait keyboard with the suggestions bar, in points: the stand-in below is this tall.
    private static let phoneKeyboardHeight: CGFloat = 336

    /// Does the keyboard cover the medium sheet when typing in the editor? Records the numbers; it isn't a pass or fail.
    /// The simulator runs headless with the hardware keyboard connected, so no soft keyboard ever comes up: a field
    /// behind the sheet takes focus with a custom input view as tall as the real keyboard instead. What the sheet does
    /// about a first responder outside it, and where the keyboard window sits, don't depend on what is typed into.
    private func probeKeyboard(_ launcher: GuestLauncher, frame: () -> CGRect?, guestView: @escaping () -> UIView?,
                               check: (String, Bool, String) -> Void) async {
        guard let window = guestView()?.window, let before = frame(), let root = window.rootViewController?.view else {
            return check("keyboard: sheet found", false, "")
        }
        let field = UITextField(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        field.inputView = UIView(frame: CGRect(x: 0, y: 0, width: window.bounds.width, height: Self.phoneKeyboardHeight))
        root.addSubview(field)
        defer { field.removeFromSuperview() }
        var keyboard: CGRect?
        let token = NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) {
            keyboard = ($0.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
        }
        defer { NotificationCenter.default.removeObserver(token) }
        let focused = field.becomeFirstResponder()
        _ = await Self.wait(5) { keyboard != nil }
        try? await Task.sleep(for: .seconds(1))
        await shoot("shot-sheet-keyboard")
        let after = frame() ?? before
        let top = keyboard?.minY ?? window.bounds.height
        // The part of the sheet's preview above the keyboard.
        let visible = max(0, min(after.maxY, top) - after.minY)
        check("keyboard (note, not a pass/fail): focus outside the sheet", focused && keyboard != nil, "keyboard \(keyboard.map { "\(Int($0.minY))–\(Int($0.maxY))" } ?? "none")")
        // The guest stays in its container, which is below the pane's header: it resized with the container.
        let guestFrame = guestView().map { $0.convert($0.bounds, to: nil) }
        let inside = guestFrame.map { after.insetBy(dx: -Self.frameTolerance, dy: -Self.frameTolerance).contains($0) } ?? false
        check("with the keyboard up the guest stays inside its container, below the header", inside,
              "guest \(guestFrame.map(Self.text) ?? "-"), container \(Self.text(after))")
        // What the guest draws is composited out of process, so its frame says nothing about its pixels: the container
        // has to clip them, and the guest has to lay itself out to the smaller container, or it draws over the header.
        let clips = launcher.guestController?.parent?.view.clipsToBounds == true
        check("with the keyboard up the container clips what the guest draws", clips, "clipsToBounds \(clips)")
        // The guest's own layout isn't compared with the container: the sample's content is taller than the shrunk
        // sheet, so it overflows by itself, and the clip above is what keeps that off the header.
        if launcher.runtime.kind == .embedded {
            let layouts = Self.guestLog(launcher).split(separator: "\n").filter { $0.contains("PREVIEW-E2E layout") }.suffix(3)
                .map { $0.replacingOccurrences(of: "PREVIEW-E2E layout ", with: "") }
            check("keyboard (note, not a pass/fail): the guest's layouts", true, layouts.joined(separator: " | "))
        }
        check("keyboard (note, not a pass/fail): medium sheet vs keyboard", true,
              "preview \(Int(before.minY))–\(Int(before.maxY)) before, \(Int(after.minY))–\(Int(after.maxY)) with the keyboard up; "
              + "\(Int(visible)) of \(Int(after.height)) pt stay above it")
        _ = field.resignFirstResponder()
    }

    private func write(_ checks: [Check]) {
        struct Result: Encodable { let checks: [Check] }
        write(Result(checks: checks))
    }
}
#endif
