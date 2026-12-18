#if DEBUG
import AgentKit
import EditRunKit
import SwiftUI
import ToolchainKit

/// The scenarios that launch guests: inline hosting (Q2), the relaunch loop and compiler robustness (Q3), latency (Q4).
extension PreviewE2E {
    struct Check: Codable { let name: String; let pass: Bool; let detail: String }

    /// Gallery.swift's previews by name, so the sample's order can change.
    private static func index(named name: String, in workspace: PreviewE2EWorkspace) throws -> Int {
        guard let block = PreviewScanner.scan(try workspace.text(of: file)).first(where: { $0.name == name }) else { throw E2EError("no preview named \(name)") }
        return block.index
    }

    struct E2EError: Error, CustomStringConvertible { let description: String; init(_ text: String) { description = text } }

    static func built(_ outcome: BuildOutcome) throws -> (GuestPackage, URL) {
        guard outcome.succeeded, let guest = outcome.guest, let run = outcome.runDirectoryURL else {
            throw E2EError("build \(outcome.status.rawValue): \(PreviewE2EWorkspace.detail(outcome) ?? "")")
        }
        return (guest, run)
    }

    /// Polls until `condition` holds; false after `seconds`.
    static func wait(_ seconds: Double = 10, every interval: Duration = .milliseconds(50), until condition: @MainActor () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: interval)
        }
        return condition()
    }

    /// What the guest printed so far (embedded runtime only: the stub runs no guest code).
    static func guestLog(_ launcher: GuestLauncher) -> String {
        guard let directory = launcher.captureDirectory else { return "" }
        return (try? String(contentsOf: directory.appendingPathComponent(GuestCaptureLocation.logFileName), encoding: .utf8)) ?? ""
    }

    /// How long the script may take to switch the simulator's appearance, and then how long the guest may take to follow it.
    static let simulatorAppearanceSeconds: Double = 120
    static let guestFollowSeconds: Double = 30

    /// Asks the script to switch the simulator's appearance, then checks the guest follows. The script answers the marker, and a
    /// busy simulator can leave `simctl ui` waiting well past the guest's own wait (seen: 35 s), so the guest is timed from when
    /// the host's own window has changed, and a simulator that never switches is its own failure.
    func checkGuestFollowsHost(_ label: String, to scheme: String, launcher: GuestLauncher, hostView: @MainActor () -> UIView?) async -> [Check] {
        func hostScheme() -> String? {
            guard let style = hostView()?.window?.traitCollection.userInterfaceStyle, style != .unspecified else { return nil }
            return style == .dark ? "dark" : "light"
        }
        func lastScheme() -> String? { Self.guestLog(launcher).split(separator: "\n").last { $0.contains("PREVIEW-E2E scheme") }.map(String.init) }
        mark("appearance", scheme + "\n")
        let isHostChanged = await Self.wait(Self.simulatorAppearanceSeconds) { hostScheme() == scheme }
        let switched = Check(name: "\(label): the simulator switched the host to \(scheme)", pass: isHostChanged, detail: "host is \(hostScheme() ?? "-")")
        guard isHostChanged else { return [switched] }
        let isFollowing = await Self.wait(Self.guestFollowSeconds) { lastScheme()?.hasSuffix(scheme) == true }
        return [switched, Check(name: "\(label): the guest follows the host to \(scheme)", pass: isFollowing, detail: lastScheme() ?? "nothing printed")]
    }

    func mark(_ name: String, _ text: String = "") {
        try? text.write(to: output.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    /// Has the script screenshot the screen as it is now: it removes the marker once it has.
    func shoot(_ name: String) async {
        mark(name)
        let marker = output.appendingPathComponent(name).path
        _ = await Self.wait(15) { !FileManager.default.fileExists(atPath: marker) }
    }

    static func text(_ size: CGSize) -> String { "\(Int(size.width.rounded()))x\(Int(size.height.rounded()))" }

    // MARK: inline

    @MainActor private final class LastLaunchStamps { var ids: [UUID] = [] }
    @MainActor private final class SceneSeen { var value = false }

    private struct InlineResult: Encodable { let runtime: String; let checks: [Check]; let guestLog: String }

    func runInline(_ launcher: GuestLauncher) async throws {
        let isEmbedded = launcher.runtime.kind == .embedded
        let workspace = try PreviewE2EWorkspace()
        var checks: [Check] = []
        func check(_ name: String, _ pass: Bool, _ detail: String = "") { checks.append(Check(name: name, pass: pass, detail: detail)) }
        func hostedSize() -> CGSize? { launcher.guestController?.viewIfLoaded.flatMap { $0.window == nil ? nil : $0.bounds.size } }
        func containerSize() -> CGSize? { launcher.guestController?.viewIfLoaded?.superview?.bounds.size }
        /// The guest's size as the host lays it out, and (embedded) as the guest itself reports it last.
        func checkSize(_ name: String, _ expected: @escaping @MainActor () -> CGSize?) async {
            let fits = await Self.wait { expected() != nil && hostedSize() == expected() && containerSize() == expected() }
            check("\(name): guest fills its container", fits, "guest \(hostedSize().map(Self.text) ?? "-"), expected \(expected().map(Self.text) ?? "-")")
            guard isEmbedded else { return }
            func lastLayout() -> String? { Self.guestLog(launcher).split(separator: "\n").last { $0.contains("PREVIEW-E2E layout") }.map(String.init) }
            let reported = await Self.wait { expected().map { lastLayout()?.contains("layout \(Self.text($0)) ") == true } ?? false }
            check("\(name): guest lays out to its container", reported, lastLayout() ?? "nothing printed")
        }

        /// The host's appearance reaches the guest (the script flips the simulator's when it sees the marker).
        func checkAppearance(_ name: String, _ scheme: String) async {
            guard isEmbedded else { return }
            checks += await checkGuestFollowsHost(name, to: scheme, launcher: launcher) { launcher.guestController?.viewIfLoaded }
        }

        /// Previews launch through `launchPreview`; what the editor would see of them is read off the launcher.
        let stamps = LastLaunchStamps()
        launcher.onLaunched = { stamps.ids.append($0) }
        let installer = GuestInstaller(root: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0])
        let sceneSeen = SceneSeen()
        func launchPreview(_ guest: GuestPackage, _ run: URL) -> Task<GuestSession.ExitReason, Never> {
            sceneSeen.value = false
            return Task {
                await launcher.launchPreview(guest: guest, projectID: workspace.projectID, runDirectory: run,
                                             onFirstScene: { sceneSeen.value = true })
            }
        }

        let (preview, previewRun) = try Self.built(await workspace.build(.preview(file: Self.file, index: Self.index(named: "Layout", in: workspace))))
        let (app, appRun) = try Self.built(await workspace.build(.app))

        let previewSlot = preview.bundleId
        harness.host = .pane
        let firstPreview = launchPreview(preview, previewRun)
        check("inline launch shows its first scene", await Self.wait(30) { sceneSeen.value })
        check("a preview launch stamps no last launch", stamps.ids.isEmpty, "\(stamps.ids.count) stamps")
        check("the project isn't reported as running while its preview is", launcher.runningProjectID == nil, "\(String(describing: launcher.runningProjectID))")
        check("the preview has its own state", launcher.previewProjectID == workspace.projectID, "\(String(describing: launcher.previewProjectID))")
        check("the runtime does run the preview", !isEmbedded || launcher.runtime.isRunning, "isRunning \(launcher.runtime.isRunning)")
        check("a preview launch leaves the app's launch report alone", launcher.lastReport == nil && launcher.lastCrash == nil, "\(String(describing: launcher.lastReport?.record.outcome))")
        check("the preview slot is installed", installer.installedBundleIDs().contains(previewSlot), "\(installer.installedBundleIDs())")
        let coverCame = await Self.wait(1) { launcher.isCoverOnScreen || GuestCoverPresenter.topViewController() is GuestCoverController }
        check("no cover for an inline launch", !coverCame)
        await checkSize("pane") { harness.paneSize }
        await shoot("shot-pane")
        if isEmbedded { await checkInput(launcher, check: check) }

        await checkAppearance("pane", "dark")

        harness.paneSize = CGSize(width: 220, height: 520)
        await checkSize("pane after a resize") { harness.paneSize }
        await shoot("shot-pane-resized")

        harness.host = .sheet
        let sheetShown = await Self.wait { hostedSize() != nil && containerSize() != harness.paneSize }
        try? await Task.sleep(for: .seconds(1))
        let medium = containerSize()
        check("the guest moves into the sheet", sheetShown, medium.map(Self.text) ?? "-")
        await checkSize("sheet, medium") { containerSize() }
        await shoot("shot-sheet-medium")
        await checkAppearance("after moving to the sheet", "light")
        harness.detent = .large
        let grew = await Self.wait { (containerSize()?.height ?? 0) > (medium?.height ?? .infinity) + 50 }
        check("a larger detent gives a taller container", grew, containerSize().map(Self.text) ?? "-")
        try? await Task.sleep(for: .seconds(1))
        await checkSize("sheet, large") { containerSize() }
        await shoot("shot-sheet-large")
        harness.host = .pane
        _ = await Self.wait { hostedSize() == harness.paneSize }
        await checkSize("back in the pane") { harness.paneSize }
        let previewLog = Self.guestLog(launcher)

        await launcher.launch(guest: app, projectID: workspace.projectID, runDirectory: appRun, editStartedAt: nil)
        check("the replaced preview ends as replaced", await firstPreview.value == .replaced)
        check("the replaced preview's state is gone", launcher.previewProjectID == nil && launcher.previewExit == nil, "\(String(describing: launcher.previewExit))")
        check("a normal Run is the running app and stamps its launch", launcher.runningProjectID == workspace.projectID && stamps.ids == [workspace.projectID], "\(stamps.ids.count) stamps")
        check("a normal Run gets the cover", await Self.wait { launcher.isCoverOnScreen && GuestCoverPresenter.topViewController() is GuestCoverController })
        let window = GuestCoverPresenter.topViewController()?.view.window?.bounds.size
        check("the cover's guest is full screen", await Self.wait { hostedSize() == window }, hostedSize().map(Self.text) ?? "-")
        if isEmbedded { check("the app under the cover runs its own entry point", await Self.wait { Self.guestLog(launcher).contains("PREVIEW-E2E app") }, "") }
        await shoot("shot-cover")
        try? await Task.sleep(for: .seconds(4))
        await shoot("shot-cover-later")

        let appBuild = launcher.lastReport?.record.build
        let secondPreview = launchPreview(preview, previewRun)
        check("an inline launch takes the cover down", await Self.wait { !launcher.isCoverOnScreen && !(GuestCoverPresenter.topViewController() is GuestCoverController) })
        await checkSize("pane after the cover") { harness.paneSize }
        check("a second preview launch still stamps nothing", stamps.ids.count == 1, "\(stamps.ids.count) stamps")
        check("the app's report is still the app's", launcher.lastReport?.record.build == appBuild && appBuild == app.buildNumber,
              "report \(String(describing: launcher.lastReport?.record.build)), app \(app.buildNumber)")
        check("the second preview shows its first scene", await Self.wait(30) { sceneSeen.value })
        launcher.stop()
        let secondEnd = await secondPreview.value
        check("stopping a preview ends it as stopped", secondEnd == .stopped, "\(secondEnd)")
        check("a stopped preview is recorded as the preview's exit", launcher.previewExit?.reason == .stopped && launcher.previewExit?.projectID == workspace.projectID,
              "\(String(describing: launcher.previewExit))")
        check("the app's exit notice is untouched by a preview", launcher.lastExit == nil, "\(String(describing: launcher.lastExit))")
        check("the guest stops", await launcher.stopLatestAndWait())
        let thirdPreview = launchPreview(preview, previewRun)
        await Task.yield()
        check("a preview launch counts as running from the call", launcher.previewProjectID == workspace.projectID, "\(String(describing: launcher.previewProjectID))")
        launcher.stopPreview()
        check("stopping a preview before its guest starts ends it as stopped", await thirdPreview.value == .stopped)
        check("nothing is left running after it", launcher.previewProjectID == nil && launcher.guestController == nil, "\(String(describing: launcher.previewProjectID))")
        let fourthPreview = launchPreview(preview, previewRun)
        _ = await Self.wait(30) { sceneSeen.value }
        launcher.stopPreview()
        let fourthEnd = await fourthPreview.value
        check("stopping a running preview ends it as stopped", fourthEnd == .stopped, "\(fourthEnd)")
        await checkQueuedStop(app: (app, appRun), preview: (preview, previewRun), projectID: workspace.projectID, check: check)
        _ = try await launcher.removeInstalled(bundleId: app.bundleId, projectID: workspace.projectID)
        check("deleting the project removes the preview slot", !installer.installedBundleIDs().contains(previewSlot), "\(installer.installedBundleIDs())")
        check("deleting the project removes the app slot", !installer.installedBundleIDs().contains(app.bundleId))
        write(InlineResult(runtime: launcher.runtime.kind.rawValue, checks: checks, guestLog: previewLog))
    }

    /// The script taps and types with HID events at the points written to `touch`; the guest says what it got.
    private func checkInput(_ launcher: GuestLauncher, check: (String, Bool, String) -> Void) async {
        func point(_ what: String) -> CGPoint? {
            let words = Self.guestLog(launcher).split(separator: "\n").last { $0.contains("PREVIEW-E2E \(what) ") }?.split(separator: " ")
            guard let words, words.count >= 2, let x = Double(words[words.count - 2]), let y = Double(words[words.count - 1]) else { return nil }
            return CGPoint(x: x + PreviewE2EHarness.paneOrigin.x, y: y + PreviewE2EHarness.paneOrigin.y)
        }
        guard let button = point("button"), let field = point("textfield") else { return check("touch targets reported", false, "") }
        mark("touch", "\(Int(button.x)) \(Int(button.y)) \(Int(field.x)) \(Int(field.y))\n")
        check("a touch reaches the guest", await Self.wait(20) { Self.guestLog(launcher).contains("PREVIEW-E2E tapped 1") }, "")
        check("typing reaches a TextField", await Self.wait(30) { Self.guestLog(launcher).localizedCaseInsensitiveContains("PREVIEW-E2E typed hello") }, "")
        await shoot("shot-keyboard")
    }

    // MARK: relaunch

    private struct Cycle: Encodable {
        let edit: Int
        let buildMs: Double
        /// Old preview gone → new first scene. The scene is reported before the guest has drawn anything.
        let gapMs: Double
        /// Old preview gone → the new view appeared, as the guest reports it (embedded only).
        let contentGapMs: Double?
        let outcome: String
        let oldStayedUpDuringBuild: Bool
        let showsEdit: Bool
        let footprintBytes: UInt64
    }

    private struct RelaunchResult: Encodable {
        let runtime: String
        let cycles: [Cycle]
        let maxLiveGuests: Int
        let controllersAlive: Int
        let deadProcesses: Int
        let checks: [Check]
    }

    private final class Weak { weak var controller: UIViewController?; init(_ controller: UIViewController?) { self.controller = controller } }

    func runRelaunch(_ launcher: GuestLauncher, cycles count: Int = 20) async throws {
        let workspace = try PreviewE2EWorkspace()
        let original = try workspace.text(of: Self.file)
        let index = try Self.index(named: "Private card", in: workspace)
        harness.host = .pane
        var cycles: [Cycle] = [], controllers: [Weak] = [], pids: [Int32] = [], maxLive = 0
        func live() -> Int {
            if let stub = launcher.runtime as? StubGuestRuntime { return stub.liveGuestNumbers.count }
            return pids.filter { $0 > 0 && getpgid($0) > 0 }.count
        }
        for edit in 1...count {
            try workspace.write(original.replacingOccurrences(of: "Card(title: \"private\")", with: "Card(title: \"edit \(edit) end\")"), to: Self.file)
            let old = launcher.guestController
            let clock = ContinuousClock(), started = clock.now
            let (guest, run) = try Self.built(await workspace.build(.preview(file: Self.file, index: index)))
            let buildMs = started.duration(to: clock.now).e2eMilliseconds
            let stayedUp = edit == 1 || (launcher.guestController === old && launcher.runtime.isRunning && old?.viewIfLoaded?.window != nil)
            let gapStart = clock.now
            let record = await launcher.launch(guest: guest, projectID: workspace.projectID, runDirectory: run, editStartedAt: started, presentation: .inline)
            let gapMs = gapStart.duration(to: clock.now).e2eMilliseconds
            controllers.append(Weak(launcher.guestController))
            if let host = launcher.guestController as? ODSGuestHostViewController { pids.append(host.pid) }
            maxLive = max(maxLive, live())
            let marker = "edit \(edit) end"
            let shows: Bool
            if launcher.runtime.kind == .embedded {
                shows = await Self.wait(5, every: .milliseconds(10)) { Self.guestLog(launcher).contains("PREVIEW-E2E card \(marker)") }
            } else {
                // The stub runs no guest code: the launched bundle must be the one built from the last edit.
                shows = (try? Data(contentsOf: URL(fileURLWithPath: guest.appPath).appendingPathComponent(guest.appName)))?.range(of: Data(marker.utf8)) != nil
            }
            let contentGapMs = launcher.runtime.kind == .embedded ? gapStart.duration(to: clock.now).e2eMilliseconds : nil
            cycles.append(Cycle(edit: edit, buildMs: buildMs, gapMs: gapMs, contentGapMs: contentGapMs, outcome: record.outcome.rawValue, oldStayedUpDuringBuild: stayedUp,
                                showsEdit: shows, footprintBytes: Memory.snapshot()?.physFootprint ?? 0))
        }
        await shoot("shot-relaunch")
        let stopped = await launcher.stopLatestAndWait()
        harness.host = .none
        _ = await Self.wait(8) { controllers.dropLast().allSatisfy { $0.controller == nil } && live() == 0 }
        // The embedded runtime keeps its latest controller until the next launch; every one before it must be gone.
        let alive = controllers.indices.dropLast().filter { controllers[$0].controller != nil }.map { $0 + 1 }
        let checks = [
            Check(name: "every cycle launched", pass: cycles.allSatisfy { $0.outcome == "launched" }, detail: ""),
            Check(name: "the old preview stays up until the build succeeds", pass: cycles.allSatisfy(\.oldStayedUpDuringBuild), detail: ""),
            Check(name: "the preview shows the last edit", pass: cycles.allSatisfy(\.showsEdit), detail: ""),
            Check(name: "at most one live guest", pass: maxLive <= 1, detail: "\(maxLive)"),
            Check(name: "old controllers are released", pass: alive.isEmpty, detail: "alive: \(alive); the latest: \(controllers.last?.controller != nil)"),
            Check(name: "nothing runs after the last stop", pass: stopped && live() == 0, detail: "\(live()) live"),
        ]
        write(RelaunchResult(runtime: launcher.runtime.kind.rawValue, cycles: cycles, maxLiveGuests: maxLive, controllersAlive: alive.count,
                             deadProcesses: pids.filter { getpgid($0) <= 0 }.count, checks: checks))
    }

    // MARK: stress

    private static let otherFile = "Unfinished.swift"
    private struct StressBuild: Encodable { let build: Int; let what: String; let status: String; let detail: String?; let reachedCompiler: Bool; let footprintBytes: UInt64? }
    private struct StressResult: Encodable { let builds: [StressBuild]; let compiled: Int; let stoppedBefore: Int; let failedToCompile: Int; let checks: [Check] }

    /// More macros to cut short than the sample has.
    private static let stressMacros = """

    @Observable final class StressModel { var name: String = ""; @ObservationIgnored var cache = 0 }

    extension EnvironmentValues { @Entry var stressAccent: Color = .red }

    struct StressView: View {
        @Bindable var model: StressModel
        @State private var isOn = false
        @State private var items: [Int] = []
        @Environment(\\.stressAccent) private var accent
        @AppStorage("stress") private var stored = 1
        @FocusState private var isFocused: Bool
        var body: some View { Toggle("On \\(items.count)", isOn: $isOn).tint(accent) }
    }

    """

    /// `-stress-builds <n>` overrides the count; `-stress-from <i>` starts at a later source, to go on after a crash.
    /// `-stress-samples <a,b>` cuts up these files of Samples/ instead, behind a preview that stays whole.
    func runStress() async throws {
        let requested = UserDefaults.standard.integer(forKey: "stress-builds")
        let count = requested > 0 ? requested : 100
        let workspace = try PreviewE2EWorkspace()
        let samples = UserDefaults.standard.string(forKey: "stress-samples")?.split(separator: ",").map(String.init) ?? []
        let folder = BuildPaths.live().resources.appendingPathComponent("Samples")
        let whole = try workspace.text(of: Self.file) + Self.stressMacros
        let original = samples.isEmpty ? whole
            : try "import SwiftUI\n#Preview { Text(\"whole\") }\n" + samples.map { try String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) }.joined(separator: "\n")
        let sources = PreviewE2ETypos.sources(from: original, count: count)
        var builds: [StressBuild] = []
        var canLink = true
        let first = UserDefaults.standard.integer(forKey: "stress-from")
        _ = try workspace.store.addFile(workspace.projectID, name: Self.otherFile)
        for (i, source) in sources.enumerated().dropFirst(first) {
            try workspace.write(source.text, to: Self.file)
            try workspace.write(source.otherFile ?? "import SwiftUI\n", to: Self.otherFile)
            mark("stress-current", "\(i) \(source.what)")   // what a crash was compiling
            let outcome = await workspace.build(.preview(file: Self.file, index: source.index))
            canLink = canLink && otc_link_can_run_again() != 0
            builds.append(StressBuild(build: i + 1, what: source.what, status: outcome.status.rawValue, detail: PreviewE2EWorkspace.detail(outcome),
                                      reachedCompiler: outcome.phases.contains { $0.phase == .frontend },
                                      footprintBytes: (i + 1) % 10 == 0 ? Memory.snapshot()?.physFootprint : nil))
        }
        try workspace.write(whole, to: Self.file)
        try workspace.write("import SwiftUI\n", to: Self.otherFile)
        let good = await workspace.build(.preview(file: Self.file, index: 0))
        let finished = builds.filter { ["succeeded", "compileFailed"].contains($0.status) }.count
        let compiled = builds.filter(\.reachedCompiler).count
        write(StressResult(builds: builds, compiled: compiled, stoppedBefore: finished - compiled, failedToCompile: builds.filter { $0.status == "compileFailed" }.count, checks: [
            Check(name: "every build compiled or reported errors", pass: finished == builds.count, detail: "\(finished) of \(builds.count)"),
            Check(name: "lld can still run", pass: canLink, detail: ""),
            Check(name: "a good build still works", pass: good.succeeded, detail: PreviewE2EWorkspace.detail(good) ?? ""),
        ]))
    }

    // MARK: timing

    private struct Timing: Encodable { let phases: [String: Double]; let buildWallMs: Double; let launchMs: Double; let totalMs: Double }
    private struct TimingResult: Encodable { let runtime: String; let warmUp: Timing; let edits: [Timing] }

    func runTiming(_ launcher: GuestLauncher, edits: Int = 5) async throws {
        let workspace = try PreviewE2EWorkspace()
        let original = try workspace.text(of: Self.file)
        let index = try Self.index(named: "Counter", in: workspace)
        harness.host = .pane
        func edit(_ n: Int) async throws -> Timing {
            try workspace.write(original.replacingOccurrences(of: "count \\(count) of", with: "count\(n) \\(count) of"), to: Self.file)
            let clock = ContinuousClock(), started = clock.now
            let outcome = await workspace.build(.preview(file: Self.file, index: index))
            let built = clock.now
            let (guest, run) = try Self.built(outcome)
            let record = await launcher.launch(guest: guest, projectID: workspace.projectID, runDirectory: run, editStartedAt: started, presentation: .inline)
            guard record.outcome == .launched else { throw E2EError("launch \(record.outcome.rawValue): \(record.detail ?? "")") }
            var phases = Dictionary(outcome.phases.map { ($0.phase.rawValue, $0.milliseconds) }, uniquingKeysWith: +)
            phases["install"] = record.installMs; phases["sign"] = record.signMs; phases["launchToFirstScene"] = record.launchToFirstSceneMs
            if launcher.runtime.kind == .embedded {
                let sceneAt = clock.now
                guard await Self.wait(10, every: .milliseconds(10), until: { Self.guestLog(launcher).contains("PREVIEW-E2E counter count\(n) 7") }) else { throw E2EError("edit \(n) never appeared") }
                phases["firstSceneToContent"] = sceneAt.duration(to: clock.now).e2eMilliseconds
            }
            return Timing(phases: phases, buildWallMs: started.duration(to: built).e2eMilliseconds,
                          launchMs: built.duration(to: clock.now).e2eMilliseconds, totalMs: started.duration(to: clock.now).e2eMilliseconds)
        }
        let warmUp = try await edit(0)
        var timings: [Timing] = []
        for n in 1...edits { timings.append(try await edit(n)) }
        _ = await launcher.stopLatestAndWait()
        write(TimingResult(runtime: launcher.runtime.kind.rawValue, warmUp: warmUp, edits: timings))
    }
}

/// Sources cut off the way typing leaves them. All but `unclosed` build the first `#Preview` and keep it whole.
enum PreviewE2ETypos {
    struct Source { let what: String; let text: String; var otherFile: String?; var index = 0 }

    /// Balanced but unfinished, as an editor that closes brackets leaves them.
    private static let bodies = [
        "", "Tex", "1", "let x = 1", "print(1)", "Text(\"a\").", "Text(\"a\").fon()", "VStack { Text() }", "if true { }", "return",
        "let l = UILabel()", "let l = UILabel(); l.text = \"x\"", "let l = UILabel(); return 3", "let l = UILabel(); l.", "let x = 1; x", "Text(\"a\").nope()", "@Previewable @State var n = 0",
        "@Previewable @State var n = 0; n += 1", "@Previewable @State var n: ; Text(\"\\(n)\")", "@Previewable @Sta var n = 0; Text(\"\")",
    ]

    static func sources(from original: String, count: Int) -> [Source] {
        guard let first = PreviewScanner.scan(original).first else { return [] }
        let bytes = Array(original.utf8)
        let start = first.macroRange.upperBound
        // One of each: a body in the previewed file; the same in another file, where the macro stays as it is.
        let unfinished = bodies.flatMap { body -> [Source] in
            let preview = "\n#Preview(\"Unfinished\") { \(body) }\n"
            return [Source(what: "here: \(body)", text: original + preview), Source(what: "other file: \(body)", text: original, otherFile: "import SwiftUI" + preview)]
        }
        let broken = unclosed(in: original)
        // A third: everything after a point is missing. A third: the same with its brackets closed.
        // A third: one line is cut short and the rest of the file follows.
        let cuts = (0..<max(0, count - unfinished.count - broken.count)).map { i -> Source in
            let offset = start + (bytes.count - start) * (i + 1) / (count + 2)
            let head = String(decoding: bytes[..<offset], as: UTF8.self)
            switch i % 3 {
            case 0: return Source(what: "cut at \(offset)", text: head)
            case 1: return Source(what: "cut and closed at \(offset)", text: head + closers(for: head))
            default:
                let lineEnd = bytes[offset...].firstIndex(of: UInt8(ascii: "\n")) ?? bytes.count
                return Source(what: "line cut at \(offset)", text: String(decoding: bytes[..<offset] + bytes[lineEnd...], as: UTF8.self))
            }
        }
        return unfinished + broken + cuts
    }

    /// The preview being built is the one that's cut off: its `}` is missing, or the file ends in its body. And the same
    /// one built while the first preview's `}` is missing, which shifts the indices.
    private static func unclosed(in original: String) -> [Source] {
        let bytes = Array(original.utf8)
        func text(_ pieces: ArraySlice<UInt8>...) -> String { String(decoding: pieces.joined(), as: UTF8.self) }
        let blocks = PreviewScanner.scan(original)
        return blocks.flatMap { block -> [Source] in
            let close = block.bodyRange.upperBound
            let first = blocks[0].bodyRange.upperBound
            return [Source(what: "selected \(block.index) has no }", text: text(bytes[..<close], bytes[(close + 1)...]), index: block.index),
                    Source(what: "file ends in selected \(block.index)", text: text(bytes[..<block.bodyRange.lowerBound]), index: block.index),
                    Source(what: "first has no }, selected \(block.index)", text: text(bytes[..<first], bytes[(first + 1)...]), index: block.index)]
        }
    }

    /// Good enough for the sample: it doesn't look inside strings, whose brackets are balanced there.
    private static func closers(for text: String) -> String {
        let pairs: [Character: Character] = ["(": ")", "[": "]", "{": "}"]
        let open = text.reduce(into: [Character]()) { stack, c in
            if let close = pairs[c] { stack.append(close) } else if c == stack.last { stack.removeLast() }
        }
        let quote = text.split(separator: "\n", omittingEmptySubsequences: false).last.map { $0.count { $0 == "\"" } % 2 == 1 } ?? false
        return (quote ? "\"" : "") + String(open.reversed())
    }
}

private extension Duration {
    var e2eMilliseconds: Double { Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15 }
}
#endif
