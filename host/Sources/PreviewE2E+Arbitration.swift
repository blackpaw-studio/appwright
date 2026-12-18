#if DEBUG
import AgentKit
import EditRunKit
import Foundation

/// What `BuildService` reported for each build, with the time it did, for `--arbitration`. It can also hold preview builds
/// on their own thread, so looking at one doesn't race the compiler. The service stays free to take other builds.
final class ArbitrationTrace: @unchecked Sendable {
    struct Entry { let mode: BuildMode; let event: BuildTrace.Event; let at: ContinuousClock.Instant }

    private let lock = NSLock()
    private var entries: [Entry] = []
    private var isHolding = false

    var holdsPreviewBuilds: Bool {
        get { lock.withLock { isHolding } }
        set { lock.withLock { isHolding = newValue } }
    }

    var buildTrace: BuildTrace {
        BuildTrace { [self] mode, event in
            let entry = Entry(mode: mode, event: event, at: .now)
            lock.withLock { entries.append(entry) }
            while event == .compiling, mode.slotKind == .preview, holdsPreviewBuilds { Thread.sleep(forTimeInterval: 0.05) }
        }
    }

    var count: Int { lock.withLock { entries.count } }

    /// How many `event`s preview builds reported from entry `index` on.
    func previewCount(_ event: BuildTrace.Event, since index: Int) -> Int {
        lock.withLock { entries.dropFirst(index) }.filter { $0.event == event && $0.mode.slotKind == .preview }.count
    }

    /// The first `event` of a build, from entry `index` on, of a preview build (`isPreview`) or of the others.
    func first(_ event: BuildTrace.Event, preview isPreview: Bool, since index: Int) -> ContinuousClock.Instant? {
        lock.withLock { entries.dropFirst(index) }
            .first { $0.event == event && ($0.mode.slotKind == .preview) == isPreview }?.at
    }
}

/// `--arbitration`: Run, and then a tests build, pressed while the pane's preview build is compiling. The real host path:
/// `ProjectBuildModel`, the pane and `BuildService`, with the pane open.
///
/// What only the build slot and the announcements guarantee, not the pane's "an app is running" observer (which acts at
/// launch, after the build): the build asked for the compiler while the preview's build had it and started after that
/// one ended; the preview went away at the tap, long before its build ended; and no preview launched from the tap on.
extension PreviewE2E {
    private static let maxAttempts = 3
    private static let tapGrace = Duration.seconds(1)

    func runArbitration(_ launcher: GuestLauncher) async throws {
        let workspace = try PreviewE2EWorkspace()
        try workspace.write(Self.layoutOnly(try workspace.text(of: Self.file)), to: Self.file)
        try Self.addTests(to: workspace)
        var checks: [Check] = []
        func check(_ name: String, _ pass: Bool, _ detail: String = "") { checks.append(Check(name: name, pass: pass, detail: detail)) }

        harness.paneEnvironment = EditorEnvironment.live(launcher: launcher, arguments: DebugLaunch.arguments)
        harness.paneProjectID = workspace.projectID
        let shown = await Self.wait(90) { launcher.previewProjectID == workspace.projectID && harness.paneModel != nil }
        check("opening the pane builds and shows its preview", shown, "preview \(String(describing: launcher.previewProjectID))")
        guard shown, let editor = harness.paneModel, let build = harness.paneEnvironment?.builder as? ProjectBuildModel else {
            return write(checks)
        }
        let base = editor.selectedText

        /// Edits the open file so the pane builds a preview, taps `run` once that build is compiling, and checks the order.
        func arbitrate(_ label: String, run: @escaping @MainActor () async -> BuildStatus) async {
            for attempt in 1...Self.maxAttempts {
                let launches = launcher.previewLaunchCount
                let mark = harness.trace.count
                harness.trace.holdsPreviewBuilds = true
                defer { harness.trace.holdsPreviewBuilds = false }
                editor.textChanged(base + "\n// \(label) \(attempt)\n", in: Self.file)
                let compiling = await Self.wait(30) { harness.trace.first(.compiling, preview: true, since: mark) != nil }
                guard compiling else { return check("\(label): the pane's preview build starts", false, "") }

                let tap = Task { @MainActor in await run() }
                let giveWay = Task { @MainActor in
                    await Self.wait(30, every: .milliseconds(10)) { launcher.previewProjectID == nil } ? ContinuousClock.now : nil
                }
                // The preview's build goes on once the tap's waits behind it, and a little after: a small preview can
                // compile faster than the guest's end is seen. It ends all the same, so a pane that gives way only when
                // the app launches does so after it.
                _ = await Self.wait(10) { harness.trace.first(.requested, preview: false, since: mark) != nil }
                try? await Task.sleep(for: Self.tapGrace)
                harness.trace.holdsPreviewBuilds = false
                let status = await tap.value
                // A preview that wrongly launches does so as its build ends, or when the retry finds the compiler free.
                try? await Task.sleep(for: .seconds(3))

                guard let requested = harness.trace.first(.requested, preview: false, since: mark),
                      let previewEnded = harness.trace.first(.ended, preview: true, since: mark),
                      requested < previewEnded else {
                    // The preview build was over before the tap got to the compiler: nothing was arbitrated.
                    if attempt < Self.maxAttempts { await reopenPane(workspace, editor, launcher); continue }
                    return check("\(label): the build was asked for while the preview build ran", false, "preview build had ended")
                }
                let started = harness.trace.first(.started, preview: false, since: mark)
                let gaveWay = await giveWay.value
                check("\(label): it waited, then built (\(status.rawValue))", status == .succeeded && started.map { $0 >= previewEnded } == true,
                      "started \(started.map { "\($0 - requested)" } ?? "never") after asking; preview ended \(previewEnded - requested) after")
                check("\(label): the pane gave way at the tap, while the preview build was still compiling",
                      gaveWay.map { $0 < previewEnded } == true,
                      gaveWay.map { "gave way \($0 - requested) after the build was asked for, preview ended \(previewEnded - requested) after" } ?? "never gave way")
                check("\(label): no preview launched from the tap on", launcher.previewLaunchCount == launches,
                      "\(launcher.previewLaunchCount - launches) launched, preview \(String(describing: launcher.previewProjectID))")
                return
            }
        }

        await arbitrate("Run") {
            let outcome = await build.build(projectID: workspace.projectID)
            return outcome?.status ?? .busy
        }
        check("Run: the app is running at the end, not a preview",
              launcher.runningProjectID == workspace.projectID && launcher.runtime.isRunning && launcher.previewProjectID == nil,
              "app \(String(describing: launcher.runningProjectID)), runtime \(launcher.runtime.isRunning), preview \(String(describing: launcher.previewProjectID))")
        await shoot("shot-arbitration-run")
        launcher.stop()
        _ = await Self.wait(20) { launcher.runningProjectID == nil && !launcher.runtime.isRunning }
        await reopenPane(workspace, editor, launcher)

        var testsEnd: TestGuestEnd?
        await arbitrate("Tests") {
            guard let outcome = await build.buildTests(projectID: workspace.projectID) else { return .busy }
            if outcome.succeeded { testsEnd = await build.launchTests(build: outcome, filter: nil, onLaunchID: { _ in }, onStarted: {}) }
            return outcome.status
        }
        check("Tests: the tests guest ran", testsEnd.map { if case .launchFailed = $0.kind { false } else { true } } ?? false,
              "\(testsEnd.map { "\($0.kind)" } ?? "no launch")")
        check("Tests: no preview is up at the end", launcher.previewProjectID == nil, "\(String(describing: launcher.previewProjectID))")

        harness.paneWanted = false
        launcher.stop()
        write(checks)
    }

    /// The pane open on a live preview again, after a Run or a tests build closed it.
    private func reopenPane(_ workspace: PreviewE2EWorkspace, _ editor: ProjectEditorModel, _ launcher: GuestLauncher) async {
        harness.paneWanted = false
        // A presentation that starts while the sheet is still going down is dropped.
        try? await Task.sleep(for: .seconds(2))
        editor.select(Self.file)
        harness.paneWanted = true
        _ = await Self.wait(90) { launcher.previewProjectID == workspace.projectID }
    }

    /// One passing test, in the SDK that has the Testing component.
    static func addTests(to workspace: PreviewE2EWorkspace) throws {
        var settings = try workspace.store.load(workspace.projectID).build
        settings.sdkVersion = SDKCatalog.testing.sdkVersion
        _ = try workspace.store.setBuildSettings(workspace.projectID, settings)
        let folder = workspace.store.directory(workspace.projectID).appendingPathComponent(BuildMode.testsFolder, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "import Testing\n\n@Test func arbitration() { #expect(1 + 1 == 2) }\n"
            .write(to: folder.appendingPathComponent("ArbitrationTests.swift"), atomically: true, encoding: .utf8)
    }
}
#endif
