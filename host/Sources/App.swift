import AgentKit
import EditRunKit
import SwiftUI
import UserNotifications

@main
struct OnDeviceSwiftApp: App {
    /// Stage 6: the embedded LiveContainer runtime and the signing certificate.
    @State private var runtime: RuntimeServices
    /// Deep links and notification taps that ask for a project's agent sheet.
    @State private var router: AgentDeepLinkRouter
    /// `appwright://run/<id>` links and the Open App intent: launch an installed app once the app is ready.
    @State private var runLinks: RunLinkRouter
    /// A .p12 opened from Files or a share sheet; the presenter shows its password prompt over whatever screen is up.
    @State private var incomingP12: IncomingP12Router
    @State private var incomingP12Presenter: IncomingP12Presenter
    /// The notification center keeps its delegate weakly.
    @State private var notificationDelegate: AgentNotificationDelegate
    /// Getting the iOS SDK; gates building app-wide.
    @State private var sdkSetup: SDKLibrary
    @State private var cacheClear: CacheClearModel
    /// The live SDK model, which launch may offer; screenshot scenes state theirs.
    private let isSDKSetupLive: Bool

    init() {
        SpawnProbe.exitIfChild()
        let runtime = RuntimeServices.live(installRoot: Self.installRoot(DebugLaunch.arguments),
                                           agentChecks: Self.agentChecks(DebugLaunch.arguments),
                                           notificationCenter: Self.notificationCenter(DebugLaunch.arguments))
        _runtime = State(initialValue: runtime)
        let incomingP12 = IncomingP12Router(ownedFolders: IncomingP12Router.systemOwnedFolders)
        let incomingP12Presenter = IncomingP12Presenter(router: incomingP12) { await runtime.importFile($0, password: $1) }
        incomingP12Presenter.startObserving()
        _incomingP12 = State(initialValue: incomingP12)
        _incomingP12Presenter = State(initialValue: incomingP12Presenter)
        let router = AgentDeepLinkRouter()
        // Created before the delegate: a built app's notification (P-12) carries a run link.
        let runLinks = RunLinkRouter()
        let delegate = AgentNotificationDelegate { AgentNotificationDelegate.route($0, agent: router, runLinks: runLinks) }
        UNUserNotificationCenter.current().delegate = delegate
        _router = State(initialValue: router)
        AppIntentDependencies.register(runLinks: runLinks, store: Self.projectStore(DebugLaunch.arguments))
        _runLinks = State(initialValue: runLinks)
        Task { AppShortcutsRefresh.update() }
        let installRoot = Self.installRoot(DebugLaunch.arguments)
        Task.detached(priority: .utility) { GuestInstaller(root: installRoot).sweepAbandonedSnapshots() }
        // Module caches used to be one per target; each SDK version has its own now, so the old folders are dead weight.
        let caches = BuildPaths.live().caches
        Task.detached(priority: .utility) {
            ModuleCachePath.removeLegacy(in: caches, targets: RunConfig.Target.allCases.map(\.rawValue))
        }
        #if DEBUG
        // Scripts can't tap the system's "Open in Appwright?" prompt that `simctl openurl` raises, so `-open-run-link <url>`
        // hands the link to the same router at launch, where it waits for the app to be ready like a cold-start link.
        if let i = DebugLaunch.arguments.firstIndex(of: "-open-run-link"), i + 1 < DebugLaunch.arguments.count,
           let url = URL(string: DebugLaunch.arguments[i + 1]) {
            runLinks.handle(url)
        }
        #endif
        _notificationDelegate = State(initialValue: delegate)
        let (sdkSetup, isLive) = Self.makeSDKSetup(DebugLaunch.arguments)
        _sdkSetup = State(initialValue: sdkSetup)
        isSDKSetupLive = isLive
        // The editor root decides between the welcome flow and this sheet; the Lab has no welcome flow.
        if isLive, Self.isLabLaunch(DebugLaunch.arguments) { sdkSetup.offerSetupIfNeeded() }
        sdkSetup.emptyTrashIfIdle()
        let cacheClear = CacheClearModel.live()
        _cacheClear = State(initialValue: cacheClear)
        ToolchainLock.onChange { held in
            Task { @MainActor in
                sdkSetup.buildRunningChanged(held)
                cacheClear.buildStateChanged()
            }
        }
        BuildActivity.app.onChange { Task { @MainActor in cacheClear.buildStateChanged() } }
    }

    /// The live model, and whether it is the live one; screenshot scenes state their own.
    static func makeSDKSetup(_ args: [String]) -> (model: SDKLibrary, isLive: Bool) {
        #if DEBUG
        if let demo = SettingsDemoScenario.sdkSetup(args) { return (demo, false) }
        #endif
        return (SDKLibrary.live(catalog: AppCatalog.shared, projectsRoot: BuildPaths.live().projectsRoot,
                                bundleResources: Bundle.main.resourceURL!, buildPlatform: BuildPaths.target.platform), true)
    }

    /// Where guests install. The UI demo runs on a scratch project store, so it gets a scratch install root too.
    static func installRoot(_ args: [String]) -> URL {
        #if DEBUG
        if UIDemo.Scene.fromLaunchArguments(args) != nil { return UIDemo.installRoot }
        #endif
        return .documentsDirectory
    }

    /// The project store the Open App intent reads; the same root `EditorEnvironment.live` builds its store on.
    static func projectStore(_ args: [String]) -> ProjectStore {
        #if DEBUG
        if UIDemo.Scene.fromLaunchArguments(args) != nil { return UIDemo.projectStore() }
        #endif
        return ProjectStore(root: BuildPaths.live().projectsRoot, defaultSDKVersion: AppCatalog.defaultSDKVersion,
                            rootFiles: ProjectRootFile.agentRootFiles())
    }

    /// Guest notifications' center (P-12): Appwright's own, except in the notify e2e, which grants authorization
    /// without the system alert.
    static func notificationCenter(_ args: [String]) -> (any GuestNotificationCenter)? {
        #if DEBUG
        if let center = NotifyE2EScenario.center(for: args) { return center }
        #endif
        return nil
    }

    /// The agent-check state. UI demo scenes get one whose Done and toast never time out, for the screenshots.
    static func agentChecks(_ args: [String]) -> AgentCheckTracker? {
        #if DEBUG
        if let scene = UIDemo.Scene.fromLaunchArguments(args) { return AgentCheckDemo.tracker(for: scene) }
        #endif
        return nil
    }

    var body: some Scene {
        WindowGroup {
            Group {
                // Scripted spike/Gate 0 runs (sim-run.sh, sim-gate0.sh) still boot straight into the Lab.
                if Self.isLabLaunch(DebugLaunch.arguments) {
                    ContentView()
                } else if Self.isPreviewE2E(DebugLaunch.arguments) {
                    Self.previewE2E
                } else if Self.isActivityGallery(DebugLaunch.arguments) {
                    Self.activityGallery
                } else if let stage = Self.liveProgressStage(DebugLaunch.arguments) {
                    Self.liveProgressDemo(stage)
                } else {
                    AppRootView(env: .live(launcher: runtime.launcher, router: router, runLinks: runLinks),
                                offersSDKSetup: isSDKSetupLive)
                }
            }
            .environment(runtime)
            .environment(sdkSetup)
            .environment(cacheClear)
            .environment(incomingP12)
            .sheet(isPresented: Bindable(sdkSetup).isPresentingSetup) { SDKSetupSheet().environment(sdkSetup) }
            // SideStore's and AltStore's certificate export calls back with appwright://certificate?cert=…&password=….
            // An agent link opens the project's sheet, a run link launches the app; anything else falls through to the runtime.
            // A .p12 or .pfx file goes to the same password prompt as Settings' "Import from file".
            .onOpenURL { if !router.handle($0) && !runLinks.handle($0) && !incomingP12.handle($0) { runtime.handleOpenURL($0) } }
        }
    }

    /// `-preview-e2e` runs the live previews spike on its own screen (DEBUG only).
    static func isPreviewE2E(_ args: [String]) -> Bool {
        #if DEBUG
        PreviewE2E.fromLaunchArguments(args) != nil
        #else
        false
        #endif
    }

    @ViewBuilder static var previewE2E: some View {
        #if DEBUG
        if let scenario = PreviewE2E.current { PreviewE2EView(scenario: scenario) }
        #endif
    }

    /// `-ui-demo agent-activity` draws the Live Activity layouts instead of the app (DEBUG only).
    static func isActivityGallery(_ args: [String]) -> Bool {
        #if DEBUG
        [.agentActivity, .agentActivityLarge].contains(UIDemo.Scene.fromLaunchArguments(args))
        #else
        false
        #endif
    }

    @ViewBuilder static var activityGallery: some View {
        #if DEBUG
        AgentActivityGallery(isLargeText: UIDemo.Scene.fromLaunchArguments(DebugLaunch.arguments) == .agentActivityLarge)
        #endif
    }

    #if DEBUG
    static func liveProgressStage(_ args: [String]) -> AgentLiveProgressDemo.Stage? { AgentLiveProgressDemo.stage(from: args) }
    static func liveProgressDemo(_ stage: AgentLiveProgressDemo.Stage) -> some View { AgentLiveProgressDemo(stage: stage) }
    #else
    static func liveProgressStage(_ args: [String]) -> Int? { nil }
    static func liveProgressDemo(_ stage: Int) -> some View { EmptyView() }
    #endif

    /// Scripted spike/Gate 0 launches (DEBUG only; a release build always opens the app).
    static func isLabLaunch(_ args: [String]) -> Bool {
        #if DEBUG
        RunConfig.fromLaunchArguments(args) != nil || args.contains("-gate0") || TestsE2E.fromLaunchArguments(args) != nil
        #else
        false
        #endif
    }
}

/// Remembers the last-picked sample/target/cache so a cold→warm pair is two relaunches.
struct RunChoiceStore {
    let defaults: UserDefaults
    static let key = "runConfig"

    func load() -> RunConfig {
        let saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(RunConfig.self, from: $0) }
        return Self.forThisPlatform(saved ?? RunConfig())
    }

    func save(_ config: RunConfig) {
        if let data = try? JSONEncoder().encode(config) { defaults.set(data, forKey: Self.key) }
    }

    /// Monotonic guest build number (CFBundleVersion, `.b<N>` suffix, IPA name).
    func nextBuildNumber() -> Int {
        let next = defaults.integer(forKey: "guestBuildNumber") + 1
        defaults.set(next, forKey: "guestBuildNumber")
        return next
    }

    /// On a device only `-target ios` is meaningful (the bundle ships only the iphoneos slice).
    static func forThisPlatform(_ config: RunConfig) -> RunConfig {
        #if targetEnvironment(simulator)
        return config
        #else
        var c = config
        c.target = .ios
        return c
        #endif
    }
}
