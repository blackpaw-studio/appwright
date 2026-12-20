#if DEBUG
import AgentKit
import EditRunKit
import Foundation
import Observation

/// `--session`: the real editor, with its pane open, and a scripted agent.
///
/// Typing, switching files and the pause toggle drive the preview. Two agent turns follow. The first runs the app and the
/// tests itself, so its end would launch the app; the second leaves that to the final check, and the user has paused. Next
/// an agent waits for an answer in another project, and the user shows the app during a turn. Then this process kills
/// itself in the middle of a preview build, and the script launches it again as `session-resume`.
extension PreviewE2E {
    /// What the next launch needs to carry on.
    private struct Killed: Codable { let projectID: UUID; let text: String; let checks: [Check] }

    private static let killedFile = "KILLED"
    /// Long enough for a launch that shouldn't happen to have happened: the typing delay, a build and a launch.
    private static let quiet: Duration = .seconds(6)

    func runSession(_ launcher: GuestLauncher) async throws {
        let workspace = try PreviewE2EWorkspace()
        try workspace.write(Self.layoutOnly(try workspace.text(of: Self.file)), to: Self.file)
        try Self.addTests(to: workspace)
        var checks: [Check] = []
        func check(_ name: String, _ pass: Bool, _ detail: String = "") { checks.append(Check(name: name, pass: pass, detail: detail)) }

        let probe = LaunchProbe(launcher: launcher, presents: false)
        let env = EditorEnvironment.live(launcher: launcher, arguments: DebugLaunch.arguments)
        harness.paneEnvironment = env
        harness.paneProjectID = workspace.projectID
        func isLive() -> Bool { launcher.previewProjectID == workspace.projectID && launcher.guestController != nil }
        let shown = await Self.wait(90) { isLive() && harness.paneModel != nil && harness.paneDriver != nil }
        check("opening the pane builds and shows its preview", shown)
        guard shown, let editor = harness.paneModel, let driver = harness.paneDriver else { return write(checks) }
        let chat = env.agentChats.session(for: try workspace.store.load(workspace.projectID))

        /// The preview launches and builds that began while `body` ran, and for a while after it.
        func previews(_ body: () async -> Void) async -> (launches: Int, builds: Int) {
            let launches = launcher.previewLaunchCount, mark = harness.trace.count
            await body()
            try? await Task.sleep(for: Self.quiet)
            return (launcher.previewLaunchCount - launches, harness.trace.previewCount(.started, since: mark))
        }

        // MARK: Typing, files, pause

        let typed = await previews {
            for n in 1...5 {
                editor.textChanged(editor.selectedText + "\n// typed \(n)\n", in: Self.file)
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        check("five quick edits give one launch", typed == (1, 1), "\(typed)")

        let away = await previews { editor.select("App.swift") }
        check("a file without previews stops the preview", away == (0, 0) && launcher.previewProjectID == nil, "\(away)")
        let back = await previews { editor.select(Self.file) }
        check("switching back builds that file's preview", back == (1, 1) && isLive(), "\(back)")

        driver.pause()
        let paused = await previews { editor.textChanged(editor.selectedText + "\n// while paused\n", in: Self.file) }
        check("an edit while paused builds nothing and says so", paused == (0, 0) && driver.state.notice == PreviewNotice.pausedOutOfDate,
              "\(paused), \(driver.state.notice ?? "no notice")")
        await shoot("shot-session-paused")
        let resumed = await previews { driver.resume() }
        check("Resume rebuilds once", resumed == (1, 1), "\(resumed)")

        // MARK: The agent

        /// One turn from its prompt to its end. The pane has to stay open, and no preview may launch or build meanwhile.
        func turn(_ label: String, _ prompt: String) async {
            let launches = launcher.previewLaunchCount, mark = harness.trace.count, appLaunches = probe.launchCount
            var closed = false, ran: Set<String> = []
            check("\(label): it starts", chat.send(prompt), chat.model.lastError ?? "")
            // Counted as the request ends, not when a poll notices: the refresh after it starts at once.
            var during: (launches: Int, builds: Int)?
            withObservationTracking { _ = chat.isRunning } onChange: {
                MainActor.assumeIsolated {
                    during = (launcher.previewLaunchCount - launches, harness.trace.previewCount(.started, since: mark))
                }
            }
            let ended = await Self.wait(300, every: .milliseconds(100)) {
                if driver.state.pane == nil { closed = true }
                if launcher.agentCheck != nil { ran.insert("check") }
                return !chat.isRunning
            }
            check("\(label): it finishes", ended && chat.model.lastError == nil, chat.model.lastError ?? "\(String(describing: chat.model.outcomeSummary?.title))")
            check("\(label): no preview launches or builds during it", during.map { $0 == (0, 0) } == true, "\(String(describing: during))")
            check("\(label): the pane stays open under its app check", !closed && ran.contains("check"), "closed \(closed), saw \(ran)")
            let checked = probe.launchCount - appLaunches
            check("\(label): the agent really launched the app", checked > 0, "\(checked) launches")
            try? await Task.sleep(for: Self.quiet)
            check("\(label): its end doesn't launch the app", probe.launchCount - appLaunches == checked && launcher.runningProjectID == nil,
                  "\(probe.launchCount - appLaunches - checked) more, app \(String(describing: launcher.runningProjectID))")
        }

        let beforeFirst = launcher.previewLaunchCount, firstMark = harness.trace.count
        await turn("a turn that ran the app and tests", Self.prompts[0])
        check("a turn that ran the app and tests: one preview launch after it",
              launcher.previewLaunchCount - beforeFirst == 1 && harness.trace.previewCount(.started, since: firstMark) == 1 && isLive(),
              "\(launcher.previewLaunchCount - beforeFirst) launches, \(harness.trace.previewCount(.started, since: firstMark)) builds")
        check("the tests ran in that turn", Self.toolResults(chat).contains { $0.contains("passed") }, Self.toolResults(chat).suffix(2).joined(separator: " | "))
        await shoot("shot-session-after-turn")

        driver.pause()
        let beforeSecond = launcher.previewLaunchCount
        await turn("a turn while paused", Self.prompts[1])
        check("a turn while paused: the pause outlives the app check's cover", driver.state.pane?.pause == .user, "\(String(describing: driver.state.pane?.pause))")
        check("a turn while paused: nothing launches after it", launcher.previewLaunchCount == beforeSecond, "\(launcher.previewLaunchCount - beforeSecond)")
        let after = await previews { driver.resume() }
        check("a turn while paused: Resume then shows the agent's work", after == (1, 1) && isLive(), "\(after)")

        try await parkedElsewhere(env, workspace, editor: editor, driver: driver, launcher, previews: previews, check: check)
        try await showAppDuringTurn(chat, workspace, driver: driver, launcher, check: check)
        harness.paneWanted = false
        launcher.stop()
        // A presentation that starts while the sheet is still going down is dropped.
        try? await Task.sleep(for: .seconds(2))
        harness.paneWanted = true
        guard await Self.wait(90, until: { isLive() }) else {
            check("the pane reopens", false)
            return write(checks)
        }

        // MARK: The host dies in the middle of a preview build

        let text = editor.selectedText + "\n// typed just before the crash\n"
        let mark = harness.trace.count
        editor.textChanged(text, in: Self.file)
        let isCompiling = await Self.wait(30, every: .milliseconds(5)) { harness.trace.previewCount(.started, since: mark) > 0 }
        check("a preview build is running", isCompiling)
        guard isCompiling else { return write(checks) }
        try JSONEncoder().encode(Killed(projectID: workspace.projectID, text: text, checks: checks))
            .write(to: output.appendingPathComponent(Self.killedFile), options: .atomic)
        kill(getpid(), SIGKILL)
    }

    private typealias PreviewCount = (launches: Int, builds: Int)

    /// An agent in another project asks and waits: this project's preview works meanwhile, and gives way again once the
    /// agent goes on.
    private func parkedElsewhere(_ env: EditorEnvironment, _ workspace: PreviewE2EWorkspace, editor: ProjectEditorModel,
                                 driver: PreviewDriver<PreviewBuild>, _ launcher: GuestLauncher,
                                 previews: (() async -> Void) async -> PreviewCount, check: (String, Bool, String) -> Void) async throws {
        let name = Self.projectName + " Other"
        for stale in workspace.store.list().projects where stale.name == name { try workspace.store.delete(stale.id) }
        let other = env.agentChats.session(for: try workspace.store.create(name: name))
        check("an agent in another project: it starts", other.send(Self.prompts[2]), other.model.lastError ?? "")
        let asks = await Self.wait(60) { other.pendingAsk != nil }
        check("an agent in another project: it asks, its request still live", asks && other.isRunning, other.model.lastError ?? "")
        // The refresh its parking starts, if the pane had paused for it.
        try? await Task.sleep(for: Self.quiet)
        let edited = await previews { editor.textChanged(editor.selectedText + "\n// while another agent waits\n", in: Self.file) }
        check("an agent in another project: an edit refreshes while it waits", edited == (1, 1) && driver.state.notice == nil,
              "\(edited), \(driver.state.notice ?? "no notice")")

        let launches = launcher.previewLaunchCount, mark = harness.trace.count
        other.model.answer(Self.answers)
        check("an agent in another project: the preview pauses when it goes on", await Self.wait(10, every: .milliseconds(10)) { driver.state.isAgentWorking }, "")
        let ended = await Self.wait(300) { !other.isRunning }
        check("an agent in another project: it finishes", ended && other.model.lastError == nil, other.model.lastError ?? "")
        try? await Task.sleep(for: Self.quiet)
        let after = (launcher.previewLaunchCount - launches, harness.trace.previewCount(.started, since: mark))
        check("an agent in another project: one preview launch after it", after == (1, 1), "\(after)")
    }

    /// The pane opened in the middle of a turn leaves the hidden app running. Show App then is the user's, like Run: the
    /// pane closes, and the end of the turn must not put a preview in the app's place.
    private func showAppDuringTurn(_ chat: AgentChatSession, _ workspace: PreviewE2EWorkspace, driver: PreviewDriver<PreviewBuild>,
                                   _ launcher: GuestLauncher, check: (String, Bool, String) -> Void) async throws {
        check("Show App during a turn: the turn starts", chat.send(Self.prompts[3]), chat.model.lastError ?? "")
        check("Show App during a turn: it waits for an answer", await Self.wait(60) { chat.pendingAsk != nil }, chat.model.lastError ?? "")
        let (app, run) = try Self.built(await workspace.build(.app))
        await launcher.launch(guest: app, projectID: workspace.projectID, runDirectory: run, editStartedAt: nil)
        _ = await Self.wait(30) { launcher.isCoverOnScreen }
        launcher.back()
        _ = await Self.wait(30) { !launcher.isCoverOnScreen }
        harness.paneWanted = false
        try? await Task.sleep(for: .seconds(2))
        harness.paneWanted = true
        let opened = await Self.wait(20) { driver.state.pane != nil }
        try? await Task.sleep(for: .seconds(1))
        let guest = launcher.guestController
        check("Show App during a turn: opening the pane leaves the hidden app running", opened && launcher.runningProjectID == workspace.projectID,
              "opened \(opened), app \(String(describing: launcher.runningProjectID))")

        launcher.show()
        check("Show App during a turn: the pane gives way", await Self.wait(3) { driver.state.pane == nil }, "")
        check("Show App during a turn: the app is on screen", await Self.wait(20) { launcher.isCoverOnScreen }, "")
        let launches = launcher.previewLaunchCount
        chat.model.answer(Self.answers)
        check("Show App during a turn: the turn ends", await Self.wait(60) { !chat.isRunning && chat.pendingAsk == nil }, chat.model.lastError ?? "")
        try? await Task.sleep(for: Self.quiet)
        check("Show App during a turn: its end leaves the app on screen",
              guest != nil && launcher.guestController === guest && launcher.isCoverOnScreen && launcher.previewLaunchCount == launches,
              "same guest \(launcher.guestController === guest), cover \(launcher.isCoverOnScreen), \(launcher.previewLaunchCount - launches) preview launches")
        await shoot("shot-session-show-app")
        launcher.back()
        _ = await Self.wait(30) { !launcher.isCoverOnScreen }
    }

    /// The launch after the crash.
    func resumeSession(_ launcher: GuestLauncher) async throws {
        let killed = try JSONDecoder().decode(Killed.self, from: Data(contentsOf: output.appendingPathComponent(Self.killedFile)))
        var checks = killed.checks
        func check(_ name: String, _ pass: Bool, _ detail: String = "") { checks.append(Check(name: name, pass: pass, detail: detail)) }
        harness.paneEnvironment = EditorEnvironment.live(launcher: launcher, arguments: DebugLaunch.arguments)
        harness.paneProjectID = killed.projectID

        let opened = await Self.wait(60) { harness.paneModel != nil && harness.paneDriver?.state.pane != nil }
        check("after a crash: the editor and its pane open", opened)
        guard opened, let editor = harness.paneModel, let driver = harness.paneDriver else { return write(checks) }
        check("after a crash: the text typed before it is there", editor.selectedText == killed.text, "\(editor.selectedText.suffix(40))")
        check("after a crash: previews start paused", driver.state.pane?.pause == .afterCrash, "\(String(describing: driver.state.pane?.pause))")
        editor.textChanged(killed.text + "\n// after the crash\n", in: Self.file)
        try? await Task.sleep(for: Self.quiet)
        check("after a crash: nothing builds until Resume", harness.trace.previewCount(.requested, since: 0) == 0 && launcher.previewLaunchCount == 0,
              "\(harness.trace.previewCount(.requested, since: 0)) builds, \(launcher.previewLaunchCount) launches")
        await shoot("shot-session-after-crash")
        driver.resume()
        check("after a crash: Resume shows the preview", await Self.wait(90) { launcher.previewProjectID == killed.projectID && launcher.guestController != nil })
        harness.paneWanted = false
        write(checks)
    }

    // MARK: The scripted agent

    private static let prompts = ["Session e2e: add a comment and test it", "Session e2e: add another comment",
                                  "Session e2e: ask, then build", "Session e2e: ask only"]
    private static let answers = [AgentAnswer(questionID: "q1", choice: "Yes")]

    private static func toolResults(_ chat: AgentChatSession) -> [String] {
        (chat.chat.thread?.messages ?? []).flatMap(\.content).compactMap {
            if case .toolResult(_, let text, _, _, _) = $0 { text } else { nil }
        }
    }

    static func scriptedAgent(model: ProjectBuildModel, documents: URL) -> AgentAssembly {
        func call(_ id: String, _ name: String, _ input: KeyValuePairs<String, JSONValue> = [:]) -> ContentBlock {
            let value = JSONValue.object(input.map { JSONValue.Member(key: $0.key, value: $0.value) })
            return .toolUse(id: id, name: name, input: value, rawInput: value.serialized())
        }
        func turn(_ calls: ContentBlock...) -> ScriptedBackend.Step {
            .turn(AgentTurn(content: calls, stopReason: .toolUse, usage: TokenUsage(input: 100, output: 10), servedModel: DemoModelID.opus))
        }
        func done(_ text: String) -> ScriptedBackend.Step {
            .turn(AgentTurn(content: [.text(text)], stopReason: .endTurn, usage: TokenUsage(input: 100, output: 10), servedModel: DemoModelID.opus))
        }
        func gallery(_ comment: String) -> String {
            let sample = BuildPaths.live().resources.appendingPathComponent("Samples/previews/\(file)")
            return layoutOnly((try? String(contentsOf: sample, encoding: .utf8)) ?? "") + "\n// \(comment)\n"
        }
        func write(_ id: String, _ comment: String) -> ContentBlock {
            call(id, "write_file", ["name": .string(file), "contents": .string(gallery(comment))])
        }
        func ask(_ id: String) -> ContentBlock {
            call(id, "ask_user", ["questions": .array([.object(["id": .string("q1"), "question": .string("Go on?"),
                                                                "options": .array([.string("Yes"), .string("No")]), "allow_text": .bool(false)])])])
        }
        let backend = ScriptedBackend([
            // Its own run covers the final check, so the turn's end is what launches the app.
            turn(write("w1", "the agent's first"), call("b1", "build")), turn(call("t1", "test")), turn(call("r1", "run")),
            done("Added and tested."),
            // Its final check launches the app, and would leave it open.
            turn(write("w2", "the agent's second"), call("b2", "build")), done("Added."),
            // In another project.
            turn(ask("q-other")), turn(call("b3", "build")), done("Built."),
            turn(ask("q-own")), done("Nothing to change."),
        ])
        return AgentAssembly(makeBackend: { _, _ in backend }, makeBuilder: { AgentBuildAdapter(model: model) },
                        launch: { await model.launchLastBuild() }, runsRoot: documents.appendingPathComponent("runs"),
                        makeAppRunner: AgentAssembly.appRunner(model: model), makeTestRunner: AgentAssembly.testRunner(model: model),
                        isPreviewOpen: { model.launcher.appTakeover.hasOpenPane })
    }
}
#endif
