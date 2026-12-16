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
    var agentSheetWanted: Bool? { PreviewE2E.current?.harness.agentSheetWanted }
    var notesSheetWanted: Bool? { PreviewE2E.current?.harness.notesSheetWanted }

    /// The sample's Gallery.swift is open, so its previews are the pane's.
    func drive(_ model: ProjectEditorModel, showStatus: @escaping () -> Void) async {
        model.select(model.project.fileOrder.contains(PreviewE2E.file) ? PreviewE2E.file : model.project.fileOrder.last ?? "")
        PreviewE2E.current?.harness.paneModel = model
    }

    func previewDriverMade(_ driver: PreviewDriver<PreviewBuild>) { PreviewE2E.current?.harness.paneDriver = driver }

    static func fromLaunchArguments(_ args: [String]) -> PanePreviewScenario? {
        PreviewE2E.fromLaunchArguments(args)?.mode.showsEditor == true ? PanePreviewScenario() : nil
    }
}

/// The pane scenario. The preview moves between the inspector column and the sheet while the guest runs, and it must
/// keep filling its container, stay the same guest, and keep following the host's appearance.
extension PreviewE2E {
    /// Smallest container that counts as a real pane: a guest squeezed to nothing would also "fill" it.
    private static let minimumPaneSide: CGFloat = 150
    /// Layout rounds to the pixel: frames within this many points count as equal.
    private static let frameTolerance: CGFloat = 1
    /// How long the script may take to switch the simulator's appearance, and then how long the guest may take to follow it.
    private static let simulatorAppearanceSeconds: Double = 120
    private static let guestFollowSeconds: Double = 30

    private static func text(_ frame: CGRect) -> String { "\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))" }

    /// The sample cut down to the one preview that reports its layout and scheme.
    static func layoutOnly(_ gallery: String) -> String {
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

        /// The appearance the host's own window has, as the script's `simctl ui appearance` leaves it.
        func hostScheme() -> String? {
            guard let style = guestView()?.window?.traitCollection.userInterfaceStyle, style != .unspecified else { return nil }
            return style == .dark ? "dark" : "light"
        }

        func checkAppearance(_ label: String, _ scheme: String) async {
            guard isEmbedded else { return }
            mark("appearance", scheme + "\n")
            func lastScheme() -> String? { Self.guestLog(launcher).split(separator: "\n").last { $0.contains("PREVIEW-E2E scheme") }.map(String.init) }
            // The script answers the marker, and a busy simulator can leave `simctl ui` waiting well past the guest's own wait
            // (seen: 35 s). Time the guest from when the host itself has changed, so only the guest's following is measured.
            let isHostChanged = await Self.wait(Self.simulatorAppearanceSeconds) { hostScheme() == scheme }
            check("\(label): the simulator switched the host to \(scheme)", isHostChanged, "host is \(hostScheme() ?? "-")")
            guard isHostChanged else { return }
            check("\(label): the guest follows the host to \(scheme)", await Self.wait(Self.guestFollowSeconds) { lastScheme()?.hasSuffix(scheme) == true }, lastScheme() ?? "nothing printed")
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

        let sizeAtStart = containerSize()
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
        // A sheet is laid out at its full height first, then comes up at its own.
        let isSameSize = await Self.wait(10) { containerSize().map(Self.text) == sizeAtStart.map(Self.text) }
        check("it comes back at the size it had", isSameSize,
              "\(containerSize().map(Self.text) ?? "-"), was \(sizeAtStart.map(Self.text) ?? "-")")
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

        // A presentation that starts while the sheet is still going down is dropped.
        try? await Task.sleep(for: .seconds(2))
        harness.paneWanted = true
        let reopened = await Self.wait(90) { guestView() != nil && launcher.previewProjectID == workspace.projectID }
        check("the pane opens again", reopened, "preview project \(String(describing: launcher.previewProjectID))")
        guard reopened else {
            await shoot("shot-pane-reopen-missing")
            return write(checks)
        }
        // A relaunch never leaves the pane blank: the script records the screen while the preview is refreshed, and
        // scripts/spike/pane-blank.py reads the pane's pixels for black frames. Embedded only: the stub draws nothing.
        if isEmbedded, let model = harness.paneModel, let window = guestView()?.window, let frame = frameInWindow() {
            // The preview from reopening the pane has to be up first: a refresh is what is recorded, not the first launch.
            func hasLaidOut() -> Bool { Self.guestLog(launcher).contains("PREVIEW-E2E layout") }
            _ = await Self.wait(60) { hasLaidOut() }
            try? await Task.sleep(for: .seconds(2))
            let before = launcher.guestController
            func relaunched() -> Bool { launcher.guestController !== before && hasLaidOut() }
            mark("burst", "\(frame.minX) \(frame.minY) \(frame.width) \(frame.height) \(window.bounds.width)\n")
            let recording = await Self.wait(30) { !FileManager.default.fileExists(atPath: output.appendingPathComponent("burst").path) }
            // A visible edit: the old colour is what the pane holds until the new guest draws, then the new one shows.
            let edited = model.selectedText.replacingOccurrences(of: "Color.yellow.opacity(0.3)", with: "Color.mint.opacity(0.6)")
            model.textChanged(edited, in: Self.file)
            let done = await Self.wait(90) { relaunched() }
            check("a refresh relaunches the preview, recorded", recording && done, "recording \(recording)")
            // The guest's drawn line lifts the cover well inside its 10 s timeout: a broken signal would leave it up.
            let lifted = await Self.wait(4) { launcher.previewDrawnSerial == launcher.previewLaunchSerial && !launcher.previewCover.state.isCovering }
            check("the cover lifts once the new guest has drawn", lifted, "drawn \(launcher.previewDrawnSerial), launched \(launcher.previewLaunchSerial), covering \(launcher.previewCover.state.isCovering)")
            try? await Task.sleep(for: .seconds(3))
            mark("burst-stop")
            _ = await Self.wait(30) { !FileManager.default.fileExists(atPath: output.appendingPathComponent("burst-stop").path) }
            await shoot("shot-relaunched")

            // The pane shrinks while its launch is covered (the keyboard comes up): the picture is taller than the pane
            // now, and the header must stay visible above it. The recording is evidence for a person to look at.
            let beforeShrunk = launcher.guestController
            mark("burst-shrink")
            _ = await Self.wait(30) { !FileManager.default.fileExists(atPath: output.appendingPathComponent("burst-shrink").path) }
            model.textChanged(edited.replacingOccurrences(of: "Color.mint.opacity(0.6)", with: "Color.yellow.opacity(0.3)"), in: Self.file)
            let covered = await Self.wait(90) { launcher.previewCover.state.isCovering }
            let keyboardField = UITextField(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
            keyboardField.inputView = UIView(frame: CGRect(x: 0, y: 0, width: window.bounds.width, height: Self.phoneKeyboardHeight))
            window.rootViewController?.view.addSubview(keyboardField)
            _ = keyboardField.becomeFirstResponder()
            let redrawn = await Self.wait(90) { launcher.guestController !== beforeShrunk && launcher.previewDrawnSerial == launcher.previewLaunchSerial }
            check("a refresh under a shrunken pane is covered, then drawn", covered && redrawn, "covered \(covered), drawn \(redrawn)")
            try? await Task.sleep(for: .seconds(2))
            _ = keyboardField.resignFirstResponder()
            keyboardField.removeFromSuperview()
            mark("burst-shrink-stop")
            _ = await Self.wait(30) { !FileManager.default.fileExists(atPath: output.appendingPathComponent("burst-shrink-stop").path) }
        }
        // A refresh that fails leaves the last good preview running, and the pane says so in its header.
        if let model = harness.paneModel, let builder = harness.paneEnvironment?.builder {
            func settled() async {
                _ = await Self.wait(5) { !builder.canBuild }
                _ = await Self.wait(90) { builder.canBuild }
            }
            let running = launcher.guestController
            let good = model.selectedText
            model.textChanged(good + "\nlet brokenOnPurpose: Int = \"not an int\"\n", in: Self.file)
            await settled()
            try? await Task.sleep(for: .seconds(1))
            check("a failed refresh keeps the last good preview running", launcher.guestController === running && launcher.previewProjectID == workspace.projectID, "preview \(String(describing: launcher.previewProjectID))")
            await shoot("shot-build-failed")
            model.textChanged(good, in: Self.file)
            await settled()
            check("a good refresh brings the preview back", await Self.wait(60) { guestView() != nil && launcher.previewProjectID == workspace.projectID }, "")
        }

        if let model = harness.paneModel, let driver = harness.paneDriver {
            await checkPaneUI(PaneScreen(launcher: launcher, model: model, driver: driver), inSheet: startsInSheet, check: check)
        }

        // Run with the pane open: the app takes the screen and the pane gives way. Back to the editor must leave the app
        // running, not reopen the pane over it (which would stop it).
        let (app, appRun) = try Self.built(await workspace.build(.app))
        await launcher.launch(guest: app, projectID: workspace.projectID, runDirectory: appRun, editStartedAt: nil)
        check("a Run with the pane open is the running app", launcher.runningProjectID == workspace.projectID, "\(String(describing: launcher.runningProjectID))")
        check("it gets the cover", await Self.wait(30) { launcher.isCoverOnScreen })
        check("the preview is gone", await Self.wait(15) { launcher.previewProjectID == nil }, "\(String(describing: launcher.previewProjectID))")
        launcher.back()
        check("Back to the editor takes the cover down", await Self.wait(30) { !launcher.isCoverOnScreen })
        // A reopened pane would replace the app a moment later: give it the time to.
        try? await Task.sleep(for: .seconds(3))
        check("Back to the editor leaves the app running", launcher.runningProjectID == workspace.projectID && launcher.runtime.isRunning,
              "running \(String(describing: launcher.runningProjectID)), runtime \(launcher.runtime.isRunning)")
        check("and the pane stays closed", launcher.previewProjectID == nil, "\(String(describing: launcher.previewProjectID))")

        // Opening the pane stops the running app, whether or not a preview follows. App.swift has no #Preview, so nothing
        // launches to replace the app and only the stop can end it.
        if let model = harness.paneModel {
            harness.paneWanted = false
            try? await Task.sleep(for: .seconds(2))
            model.select("App.swift")
            harness.paneWanted = true
            check("opening the pane stops the running app", await Self.wait(20) { launcher.runningProjectID == nil && !launcher.runtime.isRunning },
                  "app \(String(describing: launcher.runningProjectID)), runtime \(launcher.runtime.isRunning)")
            check("a file without a #Preview launches none", launcher.previewProjectID == nil, "\(String(describing: launcher.previewProjectID))")
            harness.paneWanted = false
            try? await Task.sleep(for: .seconds(2))
            model.select(Self.file)
            // The app again, for what follows.
            await launcher.launch(guest: app, projectID: workspace.projectID, runDirectory: appRun, editStartedAt: nil)
            _ = await Self.wait(30) { launcher.isCoverOnScreen }
            launcher.back()
            _ = await Self.wait(30) { !launcher.isCoverOnScreen }
            try? await Task.sleep(for: .seconds(2))
        }

        // The pane asked for while the agent's sheet is up: either it shows, and the app gives way to its preview, or
        // nothing happened and the app is still running. An app stopped for a pane nobody sees is the bug.
        harness.paneWanted = false
        harness.agentSheetWanted = true
        try? await Task.sleep(for: .seconds(3))
        harness.paneWanted = true
        try? await Task.sleep(for: .seconds(5))
        check("the pane over the agent's sheet doesn't stop the app for nothing", launcher.runningProjectID != nil || guestView() != nil,
              "app \(String(describing: launcher.runningProjectID)), preview \(String(describing: launcher.previewProjectID)), shown \(guestView() != nil)")
        check("note: the pane over the agent's sheet", true, guestView() != nil ? "shown" : "not shown")
        await shoot("shot-pane-over-agent")
        harness.agentSheetWanted = false
        check("with the agent's sheet gone the pane shows its preview", await Self.wait(90) { guestView() != nil && launcher.previewProjectID == workspace.projectID },
              "app \(String(describing: launcher.runningProjectID)), preview \(String(describing: launcher.previewProjectID))")
        // A launch that fails at once leaves no guest to end: the cover must lift all the same, not wait out its timeout.
        launcher.stopPreview()
        _ = await Self.wait(15) { launcher.previewProjectID == nil && launcher.guestController == nil && !launcher.runtime.isRunning }
        // With nothing running there is nothing to wait for, so the launch fails without yielding.
        try? await Task.sleep(for: .seconds(1))
        let broken = GuestPackage(bundleId: app.bundleId, bundleIdMode: app.bundleIdMode, buildNumber: app.buildNumber,
                                  appName: app.appName, appPath: "/nonexistent/Nope.app", milliseconds: 0)
        let reason = await launcher.launchPreview(guest: broken, projectID: workspace.projectID, runDirectory: appRun)
        let coverLifted = await Self.wait(3) { !launcher.previewCover.state.isCovering }
        check("a preview launch that fails at once lifts the cover", coverLifted, "ended \(reason), covering \(launcher.previewCover.state.isCovering)")
        await shoot("shot-launch-failed")
        let (clipped, clipDetail) = await coverPictureStaysBelowHeader()
        check("the cover's picture stays inside the pane, under the header", clipped, clipDetail)

        harness.paneWanted = false
        launcher.stop()
        _ = try? await launcher.removeInstalled(bundleId: app.bundleId, projectID: workspace.projectID)
        write(checks)
    }

    /// A picture taller than the pane must be clipped to it: rendered under a header, the header stays visible.
    @MainActor private func coverPictureStaysBelowHeader() async -> (Bool, String) {
        let size = CGSize(width: 300, height: 900)
        let picture = UIGraphicsImageRenderer(size: size).pngData { context in
            UIColor.green.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let model = PreviewStillModel()
        model.capture = { picture }
        model.send(.guestDrawn)
        model.send(.buildStarted)
        guard await Self.wait(3, until: { model.state.picture != nil }) else { return (false, "the model never took its picture") }
        model.send(.launching)
        let headerHeight: CGFloat = 40, paneHeight: CGFloat = 200
        let rendered = ImageRenderer(content: VStack(spacing: 0) {
            Color(red: 1, green: 0, blue: 0).frame(height: headerHeight)
            PreviewStillCover(model: model).frame(width: 300, height: paneHeight)
        }.frame(width: 300, height: headerHeight + paneHeight))
        rendered.scale = 1
        guard let cgImage = rendered.uiImage?.cgImage, let data = cgImage.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else {
            return (false, "nothing rendered")
        }
        // The middle of the header. Red is high in either byte order and green is low; the picture is all green.
        let offset = Int(headerHeight / 2) * cgImage.bytesPerRow + 150 * (cgImage.bitsPerPixel / 8)
        let pixel = (0..<3).map { bytes[offset + $0] }
        let isRed = pixel[1] < 60 && (pixel[0] > 200 || pixel[2] > 200)
        return (isRed, "header pixel \(pixel)")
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

    func write(_ checks: [Check]) {
        struct Result: Encodable { let checks: [Check] }
        write(Result(checks: checks))
    }
}
#endif
