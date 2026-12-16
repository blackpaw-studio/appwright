#if DEBUG
import EditRunKit
import Foundation
import Observation

/// `--session`: the real editor, with its pane open, and a scripted agent.
///
/// Typing, switching files and the pause toggle drive the preview. Two agent turns follow. The first runs the app and the
/// tests itself, so its end would launch the app; the second leaves that to the final check, and the user has paused. Then
/// this process kills itself in the middle of a preview build, and the script launches it again as `session-resume`.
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
            check("\(label): it starts", chat.send(prompt), chat.lastError ?? "")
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
            check("\(label): it finishes", ended && chat.lastError == nil, chat.lastError ?? "\(String(describing: chat.outcomeSummary?.title))")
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

    private static let prompts = ["Session e2e: add a comment and test it", "Session e2e: add another comment"]

    private static func toolResults(_ chat: AgentChatSession) -> [String] {
        (chat.chat.thread?.messages ?? []).flatMap(\.content).compactMap {
            if case .toolResult(_, let text, _, _, _) = $0 { text } else { nil }
        }
    }

    static func scriptedAgent(model: ProjectBuildModel, documents: URL) -> AgentKit {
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
        let backend = ScriptedBackend([
            // Its own run covers the final check, so the turn's end is what launches the app.
            turn(write("w1", "the agent's first"), call("b1", "build")), turn(call("t1", "test")), turn(call("r1", "run")),
            done("Added and tested."),
            // Its final check launches the app, and would leave it open.
            turn(write("w2", "the agent's second"), call("b2", "build")), done("Added."),
        ])
        return AgentKit(makeBackend: { _, _ in backend }, makeBuilder: { AgentBuildAdapter(model: model) },
                        launch: { await model.launchLastBuild() }, runsRoot: documents.appendingPathComponent("runs"),
                        makeAppRunner: AgentKit.appRunner(model: model), makeTestRunner: AgentKit.testRunner(model: model),
                        isPreviewOpen: { model.launcher.appTakeover.hasOpenPane })
    }
}
#endif
