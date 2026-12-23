import AgentKit
import AgentKitUI
import EditRunKit
import Foundation
import Observation

/// What the project editor gives the chat so it can keep the editor and the files on disk in step.
@MainActor
protocol AgentEditorHooks: AnyObject {
    /// Writes any unsaved edits to disk now. False if some couldn't be saved; the request is then not sent.
    @discardableResult func flush() -> Bool
    /// Re-reads the project from disk. A buffer that failed to save is kept, never discarded.
    func reload()
}

/// The Appwright side of one project's agent chat. The chat's UI state (composer, streaming text, steering, reviews,
/// the chat list) lives in `AgentKitUI`'s `AgentChatViewModel`, which this object owns and hosts (`AgentChatHost`);
/// what stays here is what the library can't know: the guest launch after a build, the editor, run files, background
/// running (continued task, Live Activity, notifications), the idle timer, and checkpoints.
///
/// Get it from `env.agentChats.session(for: project)`. One instance lives per project, owned by the environment, so
/// closing and reopening the chat shows the same chat, and a request keeps running with the sheet closed.
/// - Drive the chat through `model` (`send`, `answer`, `cancel`, `undo`, `newChat`, ...), and call `model.load()` when
///   the sheet or editor appears.
/// - Set `editor` from the project screen (the reference is weak). The session flushes the editor before a request
///   (a failed flush aborts the send with `lastError`, keeping the unsaved text) and reloads it after each file
///   write, at the end of a request, and after Undo.
/// - `isEditorLocked` (a request runs *or* a question waits) is what makes the editor read-only.
/// - The key is read from the Keychain at the start of every request and is never stored on this object.
@MainActor @Observable
final class AgentChatSession: AgentChatHost {
    let projectID: UUID
    let projectName: String
    /// The chat's UI state. Created with the session; it holds this session weakly as its host.
    @ObservationIgnored private(set) var model: AgentChatViewModel!
    var chat: AgentChat { model.chat }
    var isRunning: Bool { model.isRunning }
    /// The questions the agent is waiting on, including one restored from the saved thread after a relaunch.
    var pendingAsk: AgentQuestionBatch? { model.pendingAsk }
    /// The editor and file changes stay locked while a request runs and while the agent waits for answers.
    var isEditorLocked: Bool { model.isBusy || model.pendingAsk != nil || model.pendingPause != nil }
    /// What this chat's agent is doing, for the previews. A review isn't a turn: it only reads.
    var work: AgentWork {
        AgentWork(projectID: projectID, isRunning: model.isRunning, isWrappingUp: model.isWrappingUp, isWaiting: chat.isParked)
    }
    /// Sends `prompt` as a new request (no files). Returns whether it started.
    @discardableResult
    func send(_ prompt: String) -> Bool { model.send(prompt, staged: []) }

    /// Whether requests can keep running in the background on this install, once a request has found out.
    private(set) var backgroundAvailability = BackgroundAvailability.unknown
    /// Set when a run file couldn't be written; the request itself is unaffected.
    private(set) var recordError: String?
    /// The chat asked for Settings (a failed request that points at it); the sheet shell presents it and clears this.
    var isSettingsRequested = false
    /// The chat needs a key for its next request; the sheet shell presents "Add an API key" and clears this. Closing the
    /// sheet by any route also clears the model's `needsKey`, so the next keyless send raises it again.
    var isAddKeyRequested = false {
        didSet { if !isAddKeyRequested { model?.needsKey = false } }
    }

    weak var editor: (any AgentEditorHooks)?
    /// Where the launch of the latest build stands (set by the sheet shell from its builder), for the line under the
    /// latest request. Not observed itself: reading it inside a view body tracks what it reads.
    @ObservationIgnored var launchStatus: (@MainActor () -> LaunchStatus)?
    /// The unsent draft changed (the scenario harness watches it). Set by the sheet shell.
    @ObservationIgnored var onComposerChange: (@MainActor (AttachmentDraft) -> Void)?

    struct Dependencies {
        let makeBackend: @MainActor (_ key: String, _ model: AgentModel) -> any AgentBackend
        let builder: any AgentBuilding
        let isKnownSymbol: @Sendable (String) -> Bool
        let store: ProjectStore
        let runsRoot: URL
        /// The key for a provider, read once per request and never kept. Nil when the provider can't be used (no key;
        /// a custom endpoint that isn't configured). A keyless custom endpoint gets "".
        let loadKey: @MainActor (ModelProvider) -> String?
        /// The model list for the picker. Nil hides the picker.
        var makeModelPicker: (@MainActor (_ mode: ModelPickerModel.Mode, _ current: AgentModel?) -> ModelPickerModel?)?
        /// The model the user picked in Settings. It only applies to a new thread; nil before any is known.
        let selectedModel: @MainActor () -> AgentModel?
        /// A thread's provider and model ID as a model: its window, prices and image support.
        let resolveModel: @MainActor (ModelProvider, String) -> AgentModel
        let launch: @MainActor () async -> Void
        /// Whether a preview pane is open, whose refresh ends the turn instead of `launch`.
        var isPreviewOpen: @MainActor () -> Bool = { false }
        let setIdleTimerDisabled: @MainActor (Bool) -> Void
        /// The handler behind `run` and the final check, given this chat's builder and the current run folder.
        var makeAppRunner: (@MainActor (_ builder: any AgentBuilding, _ runFolder: @escaping @MainActor () -> URL?) -> AgentRunHandler?)?
        /// The handler behind `test` for one project. Nil where tests aren't offered a runtime (they report unavailable).
        var makeTestRunner: (@MainActor (_ projectID: UUID) -> AgentTestHandler)?
        var reference: AgentReference?
        /// Fetches `download_asset` files. Nil where downloads aren't offered.
        var assets: (any AssetDownloading)?
        /// The agent's own web access. Nil where it isn't offered.
        var web: AgentWeb?
        /// Where Swift packages come from, for `add_package`. Nil where packages aren't offered.
        var packages: PackageSetup?
        /// Whether a Brave Search key exists when a chat starts; only then does the new thread offer `web_search`.
        var hasSearchKey: @Sendable () -> Bool = { false }
        /// Whether the iOS SDK is installed when a chat starts; without it the new thread has no build or run tools.
        var isBuildAvailable: @Sendable (_ projectSDK: String) -> Bool = { _ in true }
        /// The minimum iOS the project builds for right now (this iPhone's, capped at the SDK); nil where it isn't known.
        var minimumOS: @Sendable (_ projectSDK: String) -> String? = { _ in nil }
        /// Background running: the continued-processing task, Live Activity and notifications. Nil where a request
        /// never leaves the foreground (screenshots, the eval).
        var background: BackgroundServices?
        var clock: () -> Date = Date.init
        var caps = AgentRunner.Caps()
        /// Titles a chat after its first request: the on-device model when there is one, else the prompt's first line.
        var titleGenerator = ChatTitleGenerator(model: nil)
        /// Keeps two requests that start in the same second from sharing a run folder.
        var makeRunSuffix: () -> String = { String(UUID().uuidString.prefix(6)).lowercased() }
    }

    /// The editor couldn't save its unsaved edits, so the request was not sent.
    struct FlushFailed: LocalizedError {
        var errorDescription: String? {
            String(localized: "Your unsaved edits couldn't be saved, so the request wasn't sent. Fix the problem shown in the editor and try again.")
        }
    }

    @ObservationIgnored let deps: Dependencies
    @ObservationIgnored private let sink: ChatSink
    @ObservationIgnored private var recorder: AgentRunRecorder?
    @ObservationIgnored private var pendingEvents: [String] = []
    /// The last seen phase was `.runningApp`, so its progress line is written once per run.
    @ObservationIgnored private var wroteRunningApp = false
    @ObservationIgnored private let coordinator: AgentBackgroundCoordinator?
    @ObservationIgnored private let lifecycleObservation: AnyObject?
    @ObservationIgnored private let requestAgentSheet: (@MainActor (UUID) -> Void)?
    @ObservationIgnored private let withdrawAgentSheet: (@MainActor (UUID) -> Void)?
    /// Identifies the request in flight. An observation callback registered for an earlier request does nothing, so
    /// it can't re-arm itself or touch the next request's state.
    @ObservationIgnored private var requestToken = UUID()
    /// The runner the coordinator already follows, so it is handed over once per request.
    @ObservationIgnored private weak var followedRunner: AgentRunner?
    @ObservationIgnored private var isTrackingAsk = false
    @ObservationIgnored private var isTrackingPause = false
    @ObservationIgnored private var isSheetVisible = false
    /// The first request's record, so its `agent.json` can take the title when the model's lands.
    @ObservationIgnored private var firstRequestRecord: (folder: URL, record: AgentRunRecord)?

    init(project: Project, dependencies: Dependencies) {
        projectID = project.id
        projectName = project.name
        deps = dependencies
        let sink = ChatSink()
        let appRunner = dependencies.makeAppRunner?(dependencies.builder, { [weak sink] in sink?.runFolder })
        let coordinator = dependencies.background.map { Self.makeCoordinator(project, $0, caps: dependencies.caps, sink: sink) }
        self.coordinator = coordinator
        requestAgentSheet = dependencies.background?.requestAgentSheet
        withdrawAgentSheet = dependencies.background?.withdrawAgentSheet
        let chat = AgentChat(
            store: dependencies.store, projectID: project.id, builder: dependencies.builder,
            isKnownSymbol: dependencies.isKnownSymbol,
            backend: { model in
                // The thread's provider and model are fixed; a removed key fails the request as a missing key.
                dependencies.makeBackend(dependencies.loadKey(model.provider) ?? "", model)
            },
            resolveModel: dependencies.resolveModel,
            clock: dependencies.clock, caps: dependencies.caps, onDelta: { sink.receive?($0) },
            prepare: { try sink.prepare?() }, runApp: appRunner, reference: dependencies.reference,
            foregroundGate: coordinator, assets: dependencies.assets, web: dependencies.web,
            packages: dependencies.packages?.manager(projectDirectory: dependencies.store.directory(project.id)),
            prefix: { [hasSearchKey = dependencies.hasSearchKey, isBuildAvailable = dependencies.isBuildAvailable,
                       minimumOS = dependencies.minimumOS, store = dependencies.store, id = project.id] in
                let settings = (try? store.load(id).build) ?? .default
                return .current(webSearch: hasSearchKey(), buildAvailable: isBuildAvailable(settings.sdkVersion),
                                build: .init(minOS: minimumOS(settings.sdkVersion), settings: settings),
                                prompt: AppwrightPrompt.config)
            },
            screenshotStore: RunsScreenshotStore(root: dependencies.runsRoot),
            test: dependencies.makeTestRunner?(project.id), prompt: AppwrightPrompt.config)
        self.sink = sink
        // Nothing shows the agent sheet yet: a request that needs the app open waits until it appears.
        coordinator?.sheetVisibilityChanged(false)
        (dependencies.builder as? AgentBuildAdapter)?.onPhase = { [weak coordinator] in coordinator?.tick() }
        lifecycleObservation = dependencies.background?.observeLifecycle { [weak coordinator] in coordinator?.lifecycleChanged() }
        model = AgentChatViewModel(
            chat: chat, host: self, store: dependencies.store, projectID: project.id, caps: dependencies.caps,
            titleGenerator: dependencies.titleGenerator, screenshotStore: RunsScreenshotStore(root: dependencies.runsRoot),
            composer: AttachmentComposer.initial())
        model.applyDebugLaunch()
        sink.receive = { [weak self] delta in self?.model.receive(delta) }
        sink.cancelRequest = { [weak self] reason in
            self?.model.cancelRequest(reason: reason)
        }
        sink.log = { [weak self] line in self?.pendingEvents.append(line) }
        sink.availabilityChanged = { [weak self] in self?.backgroundAvailability = $0 }
        sink.prepare = { [weak self] in
            // Runs before the files are hashed or snapshotted, so the request sees the user's latest typing.
            if self?.editor?.flush() == false { throw FlushFailed() }
        }
    }

    private static func makeCoordinator(_ project: Project, _ services: BackgroundServices, caps: AgentRunner.Caps,
                                        sink: ChatSink) -> AgentBackgroundCoordinator {
        AgentBackgroundCoordinator(
            projectID: project.id, projectName: project.name, symbol: project.icon.symbol,
            tintHex: AgentActivityMapping.tintHex(project.icon.tint), scheduler: services.scheduler,
            presenter: services.makePresenter(), notifier: services.notifier, lifecycle: services.lifecycle,
            defaults: services.defaults, submissionCounter: services.counter, work: services.work, now: services.now,
            schedule: services.schedule, turnCap: caps.maxTurns,
            cancelRequest: { [weak sink] in sink?.cancelRequest?($0) }, log: { [weak sink] in sink?.log?($0) },
            availabilityChanged: { [weak sink] in sink?.availabilityChanged?($0) })
    }

    /// The project is being deleted: stop the run and drop the chat without writing anything into its folder.
    func discard() { model.discard() }

    // MARK: Checkpoints

    /// Every checkpoint of the project, newest first.
    func checkpoints() -> [Checkpoint] { chat.checkpoints() }

    /// How many files differ between the project now and `checkpoint`; nil when it can't be read.
    func diffCount(of checkpoint: Checkpoint) -> Int? { try? chat.checkpointDiffCount(id: checkpoint.id) }

    /// Saves the project as it is now. Unsaved typing reaches disk first so the checkpoint includes it.
    @discardableResult
    func saveCheckpoint(name: String) -> Bool {
        guard !model.isBusy, model.pendingAsk == nil else { return false }
        if editor?.flush() == false {
            model.lastError = String(localized: "Your unsaved edits couldn't be saved, so no checkpoint was made. Fix the problem shown in the editor and try again.")
            return false
        }
        do {
            try chat.saveCheckpoint(name: name)
            model.lastError = nil
            return true
        } catch {
            model.handle(error)
            return false
        }
    }

    /// Deletes a manual checkpoint.
    func deleteCheckpoint(_ checkpoint: Checkpoint) {
        guard !model.isBusy else { return }
        do { try chat.deleteCheckpoint(id: checkpoint.id) } catch { model.handle(error) }
    }

    /// Puts the project back to `checkpoint`, after saving the current state as a before-restore checkpoint.
    @discardableResult
    func restore(_ checkpoint: Checkpoint) -> Bool {
        guard !model.isBusy, model.pendingAsk == nil else { return false }
        // Like Undo, a restore rewrites files from disk, so unsaved typing must reach disk first.
        if editor?.flush() == false {
            model.lastError = String(localized: "Your unsaved edits couldn't be saved, so nothing was restored. Fix the problem shown in the editor and try again.")
            return false
        }
        defer { editor?.reload() }
        do {
            let restored = try chat.restoreCheckpoint(id: checkpoint.id)
            if restored { model.lastError = nil }
            return restored
        } catch {
            model.handle(error)
            return false
        }
    }

    // MARK: AgentChatHost: models and keys

    var defaultModel: AgentModel? { deps.selectedModel() }
    func resolveModel(_ ref: ModelRef) -> AgentModel { deps.resolveModel(ref.provider, ref.id) }
    func makeModelPicker(_ mode: ModelPickerModel.Mode, current: AgentModel?) -> ModelPickerModel? {
        deps.makeModelPicker?(mode, current)
    }
    func hasKey(for ref: ModelRef) -> Bool { deps.loadKey(ref.provider) != nil }
    var canOpenSettings: Bool { true }
    func openSettings() { isSettingsRequested = true }
    func requestAPIKey(for provider: ModelProvider) { isAddKeyRequested = true }

    // MARK: AgentChatHost: what the chat shows

    func resultLine(forRequest index: Int) -> AgentChatResultLine? { launchStatus?().resultLine }
    var notices: [String] { [recordError].compactMap { $0 } }
    var composerNote: String? { AgentBackgroundNote.text(for: backgroundAvailability) }

    // MARK: AgentChatHost: request lifecycle

    func requestWillStart() async {
        deps.setIdleTimerDisabled(true)
        pendingEvents = []
        recordError = nil
        recorder = AgentRunRecorder(folder: deps.runsRoot.appendingPathComponent(
            AgentRunFiles.folderName(startedAt: deps.clock(), projectName: projectName, unique: deps.makeRunSuffix())))
        sink.runFolder = recorder?.folder
        (deps.builder as? any AgentLaunchBuilding)?.beginRequest()
        requestToken = UUID()
        isTrackingAsk = true
        followedRunner = nil
        observeAsk(requestToken)
        observePause(requestToken)
        await coordinator?.requestStarted()
    }

    /// Writes one progress line per turn that has come back, and reloads the editor after file writes.
    func requestProgressDidChange(runner: AgentRunner, newEntries: [AgentLogEntry]) {
        if followedRunner !== runner {
            followedRunner = runner
            coordinator?.observe(runner)
        }
        noteRunningPhase(of: runner)
        guard !newEntries.isEmpty else { return }
        var wroteFiles = false
        for entry in newEntries {
            pendingEvents.append(AgentProgressLine.event(entry.kind))
            switch entry.kind {
            case .turnUsage(let turn, _, _): writeProgress(phase: "turn \(turn)", runner: runner)
            case .fileWritten: wroteFiles = true
            case .fileDeleted: wroteFiles = true
            case .askedQuestions: writeProgress(phase: "asking", runner: runner)
            default: break
            }
        }
        if wroteFiles { editor?.reload() }
    }

    func requestDidFinish(_ summary: AgentRequestSummary?) async {
        // The runner's final check may already have left the app open: launching again would be a second launch.
        // With a preview pane open the turn ends in its refresh, which needs the guest the app would take.
        var launches = false
        if let summary {
            recordFinished(summary)
            launches = model.activeRunner?.endLaunch == .needed && !deps.isPreviewOpen()
        }
        // A request that never got a runner (a failed flush, a cancel before the run) still ends its activity.
        if followedRunner == nil { coordinator?.requestAbandoned() }
        isTrackingAsk = false
        isTrackingPause = false
        withdrawAgentSheet?(projectID)
        deps.setIdleTimerDisabled(false)
        if launches { await launchBuild() }
    }

    func saveUnsavedEdits() -> Bool { editor?.flush() ?? true }
    func projectFilesChanged() { editor?.reload() }

    /// The chat sheet reports whether it is on screen. A request that needs the app open (to run it) waits for this.
    func chatVisibilityDidChange(isVisible: Bool) {
        isSheetVisible = isVisible
        coordinator?.sheetVisibilityChanged(isVisible)
    }

    func composerDidChange(_ draft: AttachmentDraft) { onComposerChange?(draft) }

    func chatTitleDidChange(chatID: UUID, title: String?) { patchFirstRequestRecord(for: chatID) }

    // MARK: Run files

    private func recordFinished(_ summary: AgentRequestSummary) {
        guard let runner = model.activeRunner else { return }
        writeProgress(phase: "finished: \(summary.outcome)", runner: runner)
        let record = runner.makeRecord(threadRequest: summary.index, chatID: chat.chatID,
                                       chatTitle: chat.activeMeta?.title ?? ChatTitle.fallback(prompt: summary.prompt))
        do { try recorder?.write(record) } catch {
            recordError = String(localized: "Couldn't save agent.json: \(error.localizedDescription)")
        }
        if summary.index == 0, let folder = recorder?.folder { firstRequestRecord = (folder, record) }
    }

    /// Launches the build this request made. A builder that can't target one build falls back to the app-wide latest.
    private func launchBuild() async {
        guard let builder = deps.builder as? any AgentLaunchBuilding else { return await deps.launch() }
        if await !builder.launchRequestBuild() {
            model.lastError = String(localized: "The app built, but couldn't be launched: another build was running. Use Build & Run.")
        }
    }

    /// Rewrites the first request's `agent.json` with the chat's current title, if that request belongs to chat `id`.
    private func patchFirstRequestRecord(for id: UUID) {
        guard let held = firstRequestRecord, held.record.chatID == id,
              let title = model.chats.first(where: { $0.id == id })?.meta.title, title != held.record.chatTitle else { return }
        let updated = held.record.settingChat(id: id, title: title)
        do { try AgentRunRecorder(folder: held.folder).write(updated); firstRequestRecord = (held.folder, updated) } catch {
            recordError = String(localized: "Couldn't save agent.json: \(error.localizedDescription)")
        }
    }

    // MARK: Observation of the request

    /// The screen may lock while the agent waits for answers or for the user to open the app on the sheet, which can
    /// take hours: release the idle-timer lock then, and take it back once the wait is over. Re-registers after every change.
    private func observeAsk(_ token: UUID) {
        withObservationTracking { _ = chat.pendingAsk; _ = chat.pausedFor } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, token == requestToken, isTrackingAsk else { return }
                deps.setIdleTimerDisabled(chat.pendingAsk == nil && chat.pausedFor == nil)
                observeAsk(token)
            }
        }
    }

    /// A request waiting for the user to look at the app, while the app is open but the sheet isn't showing: ask the
    /// project screen to bring the sheet up. Re-registers after every change.
    private func observePause(_ token: UUID) {
        isTrackingPause = true
        withObservationTracking { _ = chat.pausedFor } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, token == requestToken, isTrackingPause else { return }
                if chat.pausedFor == nil { withdrawAgentSheet?(projectID) } else if !isSheetVisible { requestAgentSheet?(projectID) }
                observePause(token)
            }
        }
    }

    /// One "running app" line when the app starts running (the run can last many seconds), not after it ends.
    private func noteRunningPhase(of runner: AgentRunner) {
        let isRunning: Bool = if case .runningApp = runner.phase { true } else { false }
        if isRunning && !wroteRunningApp { writeProgress(phase: "running app", runner: runner) }
        wroteRunningApp = isRunning
    }

    private func writeProgress(phase: String, runner: AgentRunner) {
        // Accepted risk (as in Stage 4): observation coalesces changes, so totals may already include later turns.
        let line = AgentProgressLine(turn: runner.turns, phase: phase, usage: runner.usage, costUSD: runner.costUSD,
                                     builds: runner.builds, failedBuilds: runner.failedBuilds,
                                     wallTimeSeconds: runner.wallTimeSeconds, events: pendingEvents)
        pendingEvents = []
        do { try recorder?.append(line) } catch {
            recordError = String(localized: "Couldn't save progress.jsonl: \(error.localizedDescription)")
        }
    }
}

extension LaunchStatus {
    /// The line under the latest request for where its build's launch stands.
    var resultLine: AgentChatResultLine {
        switch self {
        case .none, .preparing:
            AgentChatResultLine(systemImage: "", text: String(localized: "Launching the app…"), isInProgress: true)
        case .running:
            AgentChatResultLine(systemImage: "arrow.up.forward.app", text: String(localized: "App launched"), tone: .success)
        case .exited:
            AgentChatResultLine(systemImage: "stop.circle", text: String(localized: "App stopped"))
        case .blocked(let outcome, let detail):
            AgentChatResultLine(systemImage: "exclamationmark.triangle.fill",
                                text: PipelineNoticeView.blockedText(outcome, detail), tone: .warning)
        }
    }
}

/// Lets the chat's closures reach the session, which doesn't exist yet when the chat is made.
@MainActor
private final class ChatSink {
    var receive: (@MainActor (AgentDelta) -> Void)?
    var prepare: (@MainActor () throws -> Void)?
    /// The current request's run folder, for the app check's launch records.
    var runFolder: URL?
    /// The coordinator's way to stop the request (a background expiry) and to note things in the progress log.
    var cancelRequest: (@MainActor (AgentCancelReason) -> Void)?
    var log: (@MainActor (String) -> Void)?
    /// The coordinator found out whether this install can run requests in the background.
    var availabilityChanged: (@MainActor (BackgroundAvailability) -> Void)?
}

/// One `AgentChatSession` per project, owned by the environment so the chat outlives any view. Observable, so the
/// app-wide accessory follows sessions as they start and finish requests.
@MainActor @Observable
final class AgentChatRegistry {
    private var sessions: [UUID: AgentChatSession] = [:]
    @ObservationIgnored private let make: @MainActor (Project) -> AgentChatSession

    init(make: @escaping @MainActor (Project) -> AgentChatSession) { self.make = make }

    func session(for project: Project) -> AgentChatSession {
        if let existing = sessions[project.id] { return existing }
        let session = make(project)
        sessions[project.id] = session
        return session
    }

    /// A request is in flight for this project. Never creates a session.
    func isRunning(projectID: UUID) -> Bool { sessions[projectID]?.isRunning ?? false }

    /// A request is in flight or waiting on the person (questions, a paused run): the project's files belong to the
    /// agent until it ends. Never creates a session.
    func isBusy(projectID: UUID) -> Bool { sessions[projectID]?.isEditorLocked ?? false }

    /// Whether `projectID`'s preview must wait for an agent, in this project or another. Never creates a session.
    func holdsPreview(of projectID: UUID) -> Bool { AgentWork.holdsPreview(of: projectID, sessions.values.map(\.work)) }

    /// The request to show app-wide: one in flight or waiting for answers, questions first. Never creates a session.
    var accessoryStatus: AgentAccessoryStatus? {
        AgentAccessoryStatus.prominent(sessions.values.compactMap { session in
            AgentAccessoryStatus(projectID: session.projectID, projectName: session.projectName,
                                 isRunning: session.isRunning, phase: session.chat.currentRunner?.phase,
                                 questionCount: session.pendingAsk?.questions.count ?? 0)
        })
    }

    /// Drops a project's session (after the project is deleted), cancelling any request in flight and writing nothing.
    func discard(projectID: UUID) {
        sessions.removeValue(forKey: projectID)?.discard()
    }
}
