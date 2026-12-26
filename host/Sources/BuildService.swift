import Foundation
import AgentKit
import EditRunKit
import ToolchainKit

/// How one build attempt ended.
enum BuildStatus: String, Codable, Sendable {
    case succeeded
    /// The frontend reported errors (see `diagnostics`); nothing was linked or packaged.
    case compileFailed
    case linkFailed
    case packageFailed
    /// A Swift package the project uses failed to compile; the code isn't the user's.
    case dependencyFailed
    /// lld cannot run again in this process; the app must be restarted.
    case needsRestart
    /// Another build was already running; this call did nothing.
    case busy
    /// Snapshot / argument / filesystem problem before the compiler ran.
    case setupFailed
    /// The project's iOS SDK isn't installed (`missingSDKVersion` says which); nothing ran.
    case sdkMissing
}

struct BuildOutcome: Codable, Sendable {
    let status: BuildStatus
    /// Human-readable one-liner for non-compile failures (nil on success and compile errors), in the person's language.
    let message: String?
    /// `message` in English, which is all the agent reads; nil in outcomes saved before the app was localizable.
    let modelMessage: String?
    let projectID: UUID
    let moduleName: String
    let buildNumber: Int
    /// Phases that ran, in order (frontend, link, package). `launch` is added once the guest shows its first scene.
    var phases: [PhaseTiming]
    let diagnostics: [Diagnostic]
    let guest: GuestPackage?
    let footprintBeforeBytes: UInt64
    let footprintAfterBytes: UInt64
    /// 1 for the first compile in this process (shared with `Runner`).
    let runIndexInProcess: Int
    let runDirectory: String?
    /// The frontend and link were skipped because the sources match the last successful build; only packaging ran.
    var compileSkipped = false
    /// Fingerprint and project-relative path of the executable kept for reuse (set after a successful link or reuse).
    var sourceDigest: String?
    var executablePath: String?
    /// The package modules this build compiled (nil when none, or in outcomes saved before packages existed).
    var compiledPackages: [CompiledPackage]?
    /// For `.sdkMissing`: the SDK version the project asks for.
    var missingSDKVersion: String?
    /// `diagnostics` in English, set only when some were worded for the person (the compiler's own always are English).
    var modelDiagnostics: [Diagnostic]?

    /// What the agent reads.
    var diagnosticsForModel: [Diagnostic] { modelDiagnostics ?? diagnostics }

    /// Both renderings of `message`.
    var buildMessage: BuildMessage? {
        message.map { BuildMessage(user: $0, model: modelMessage ?? $0) }
    }

    var succeeded: Bool { status == .succeeded }
    var footprintDeltaBytes: Int64 { Int64(footprintAfterBytes) - Int64(footprintBeforeBytes) }
    var errorCount: Int { diagnostics.filter { $0.severity == .error }.count }
    var runDirectoryURL: URL? { runDirectory.map { URL(fileURLWithPath: $0) } }
}

/// Where the toolchain lives and where builds go.
struct BuildPaths: Sendable {
    let resources: URL
    let frameworks: URL
    let projectsRoot: URL
    let runsRoot: URL
    let caches: URL
    /// Where the iOS SDK comes from: downloaded into Application Support, or bundled in dev builds.
    let sdks: SDKLocator

    var toolchain: ToolchainLayout { ToolchainLayout(resources: resources, frameworks: frameworks, sdks: sdks, runtimeCache: caches) }

    /// Whether any SDK for this target is installed.
    var isSDKInstalled: Bool { (try? toolchain.sdkPath(for: Self.target.platform)) != nil }

    /// Whether the SDK `version` is installed for this target. The simulator SDK is bundled and has no versions.
    func isSDKInstalled(version: String) -> Bool {
        (try? toolchain.sdkPath(for: Self.target.platform, projectSDK: version)) != nil
    }

    /// The module cache for builds against the SDK the locator resolves now (probes and the Lab).
    func moduleCache(for target: RunConfig.Target) -> URL {
        ModuleCachePath.url(caches: caches, target: target.rawValue, sdks: sdks, sdkName: target.platform.sdkName)
    }

    static func live() -> BuildPaths {
        let runner = Runner.live()
        return BuildPaths(resources: runner.resources, frameworks: runner.frameworks,
                          projectsRoot: runner.documents.appendingPathComponent("Projects"),
                          runsRoot: runner.documents.appendingPathComponent("runs"), caches: runner.caches, sdks: runner.sdks)
    }

    static var target: RunConfig.Target {
        #if targetEnvironment(simulator)
        .sim
        #else
        .ios
        #endif
    }
}

/// Where a build is in its turn for the compiler, for scenarios that check the order builds ran in. Production passes
/// `.none`.
struct BuildTrace: Sendable {
    /// `compiling` comes from the build's own thread, the others from the service: only there may `record` block.
    enum Event: Sendable { case requested, started, compiling, ended }
    let record: @Sendable (BuildMode, Event) -> Void
    static let none = BuildTrace { _, _ in }
}

/// Edit → compile → link → package for one project. The toolchain calls block, so the pipeline runs on its own thread;
/// the actor records the project's last result and puts each build in line for the compiler through a `BuildSlot`:
/// Run, tests and the agent wait for a preview build, and two of those at once give `.busy`.
actor BuildService {
    private let paths: BuildPaths
    private let target: RunConfig.Target
    private let slot: BuildSlot
    private let trace: BuildTrace
    private let packageSetup: PackageSetup
    private let activity: BuildActivity

    init(paths: BuildPaths = .live(), target: RunConfig.Target = BuildPaths.target, slot: BuildSlot = BuildSlot(),
         trace: BuildTrace = .none, packageSetup: PackageSetup? = nil,
         activity: BuildActivity = .app) {
        self.activity = activity
        self.packageSetup = packageSetup ?? AgentAssembly.livePackages(caches: paths.caches.resolvingSymlinksInPath())
        self.paths = paths
        self.target = target
        self.slot = slot
        self.trace = trace
    }

    /// Returns `.busy` at once when another build has the compiler, except for a Run, tests or agent build that finds a
    /// preview build running: that waits its turn, and goes first. `progress` fires when a phase begins (from the build
    /// thread); `log` gets each log line.
    func build(projectID: UUID, buildNumber: Int, mode: BuildMode = .app,
               progress: @escaping @Sendable (BuildPhase) -> Void = { _ in },
               packageProgress: @escaping @Sendable (PackageBuildProgress) -> Void = { _ in },
               downloading: @escaping @Sendable (Bool) -> Void = { _ in },
               log: @escaping @Sendable (String) -> Void = { _ in }) async -> BuildOutcome {
        trace.record(mode, .requested)
        // Counted from here, not from the compiler: Clear Cache must not remove what this build is about to read.
        guard activity.beginBuild() else {
            return BuildPipeline.early(.busy, BuildPipeline.compilerBusy, projectID: projectID, buildNumber: buildNumber)
        }
        defer { activity.endBuild() }
        let turn = await slot.withSlot(mode.slotKind) {
            await self.runBuild(projectID: projectID, buildNumber: buildNumber, mode: mode, progress: progress,
                                packageProgress: packageProgress, downloading: downloading, log: log)
        }
        switch turn {
        case .ran(let outcome):
            return outcome
        case .busy:
            return BuildPipeline.early(.busy, BuildMessage("A build is already running."), projectID: projectID, buildNumber: buildNumber)
        case .cancelled:
            return BuildPipeline.early(.busy, BuildMessage("The build was cancelled before it started."), projectID: projectID,
                                       buildNumber: buildNumber)
        }
    }

    /// The build itself, run while the caller holds the slot.
    private func runBuild(projectID: UUID, buildNumber: Int, mode: BuildMode, progress: @escaping @Sendable (BuildPhase) -> Void,
                          packageProgress: @escaping @Sendable (PackageBuildProgress) -> Void,
                          downloading: @escaping @Sendable (Bool) -> Void,
                          log: @escaping @Sendable (String) -> Void) async -> BuildOutcome {
        trace.record(mode, .started)
        defer { trace.record(mode, .ended) }
        let pipeline = BuildPipeline(paths: paths, target: target, deviceOS: ProcessInfo.processInfo.operatingSystemVersion)
        // Caches can be emptied (by Clear Cache or by iOS), so missing packages are downloaded again first.
        let fetchFailure = mode.mayDownloadPackages
            ? await pipeline.fetchMissingPackages(projectID: projectID, buildNumber: buildNumber, setup: packageSetup,
                                                  downloading: downloading)
            : nil
        let outcome: BuildOutcome = if let fetchFailure { fetchFailure } else { await withCheckedContinuation { continuation in
            Thread.detachNewThread { [trace] in
                trace.record(mode, .compiling)
                let outcome = ToolchainLock.withLock {
                    pipeline.run(projectID: projectID, buildNumber: buildNumber, mode: mode, progress: progress,
                                     packageProgress: packageProgress, log: log)
                } ?? BuildPipeline.early(.busy, BuildPipeline.compilerBusy,
                                         projectID: projectID, buildNumber: buildNumber)
                continuation.resume(returning: outcome)
            }
        } }
        // LastBuild (and the project's "Built #N" line) describes the app; tests and preview builds leave it alone.
        if mode.recordsLastBuild { pipeline.recordLastBuild(outcome) }
        return outcome
    }
}

/// The synchronous body of a build. Value type; everything it touches is passed in.
struct BuildPipeline: Sendable {
    let paths: BuildPaths
    let target: RunConfig.Target
    /// The phone's iOS (the runtime's on the simulator), resolved with the SDK into the deployment target for each build.
    let deviceOS: OperatingSystemVersion

    /// Whatever holds the compiler's lock: a Lab run, an SDK delete or a cache clear.
    static var compilerBusy: BuildMessage { BuildMessage("The compiler is busy. Try again in a moment.") }
    static var relink: BuildMessage { BuildMessage("Restart the app to build again.") }
    /// `relink` for the screen.
    static var relinkMessage: String { relink.user }
    static let sdkMissing: LocalizedStringResource = "Get the iOS SDK to build. Go to Settings > Signing & Runtime > iOS SDK."
    /// Frameworks whose names a project module must never take (kept even if the SDK slice omits them).
    private static let alwaysReserved: Set<String> = ["Swift", "SwiftUI", "Foundation", "UIKit", "Combine", "Darwin",
                                                       "Dispatch", "Observation", "CoreGraphics", "Builtin", "main"]

    /// Keeps the current folder and, per module, the newest one holding a packaged app: failed builds leave folders
    /// without one, and the preview on screen (or a Retry) still needs the last that built.
    static func pruneOldPreviewRuns(in runsRoot: URL, keep current: Set<String>) {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: runsRoot.path)) ?? []
        let packaged = PreviewRunFolders.newestPackaged(names) { name in
            let contents = (try? fm.contentsOfDirectory(atPath: runsRoot.appendingPathComponent(name).path)) ?? []
            return contents.contains { $0.hasSuffix(".app") }
        }
        for name in PreviewRunFolders.toDelete(names, keep: current.union(packaged)) {
            try? fm.removeItem(at: runsRoot.appendingPathComponent(name))
        }
    }

    static func early(_ status: BuildStatus, _ message: BuildMessage?, projectID: UUID, buildNumber: Int,
                      module: String = "", footprint: UInt64 = 0, diagnostics: [Diagnostic] = []) -> BuildOutcome {
        BuildOutcome(status: status, message: message?.user, modelMessage: message?.model, projectID: projectID, moduleName: module,
                     buildNumber: buildNumber, phases: [], diagnostics: diagnostics, guest: nil,
                     footprintBeforeBytes: footprint, footprintAfterBytes: footprint, runIndexInProcess: 0, runDirectory: nil)
    }

    func run(projectID: UUID, buildNumber: Int, mode: BuildMode = .app, progress: @Sendable (BuildPhase) -> Void,
             packageProgress: @escaping @Sendable (PackageBuildProgress) -> Void = { _ in },
             log: @escaping @Sendable (String) -> Void) -> BuildOutcome {
        let fm = FileManager.default
        let store = ProjectStore(root: paths.projectsRoot, rootFiles: ProjectRootFile.agentRootFiles())
        let footprintBefore = Memory.snapshot()?.physFootprint ?? 0
        func fail(_ status: BuildStatus, _ message: BuildMessage, module: String = "") -> BuildOutcome {
            log(message.model)
            return Self.early(status, message, projectID: projectID, buildNumber: buildNumber, module: module,
                              footprint: footprintBefore)
        }
        guard otc_link_can_run_again() != 0 else { return fail(.needsRestart, Self.relink) }
        let project: Project
        do { project = try store.load(projectID) } catch { return fail(.setupFailed, BuildMessage(cause: error) { "Can't load project: \($0)" }) }

        let projectSDK = project.build.sdkVersion
        if !paths.isSDKInstalled(version: projectSDK) {
            let message = BuildSetupMessage.projectSDKMissing(projectSDK)
            log(message.model)
            var outcome = Self.early(.sdkMissing, message, projectID: projectID, buildNumber: buildNumber, footprint: footprintBefore)
            outcome.missingSDKVersion = projectSDK
            return outcome
        }

        let projectDir = store.directory(projectID)
        let packages: ProjectPackages
        do { packages = try loadPackages(projectDirectory: projectDir) }
        catch let error as ProjectPackagesError { return fail(.setupFailed, error.message) }
        catch { return fail(.setupFailed, BuildMessage(cause: error) { "Can't read the project's packages: \($0)" }) }

        let runIndex = ProcessRunCounter.next()
        let module = ModuleName.derive(projectName: project.name, reserved: reservedModuleNames(sdkVersion: projectSDK).union(packages.moduleNames))
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let isPreviewBuild: Bool = { if case .preview = mode { true } else { false } }()
        let runDir = paths.runsRoot.appendingPathComponent(
            PreviewRunFolders.name(stamp: stamp, module: module, buildNumber: buildNumber, isPreview: isPreviewBuild))
        // Previews build on every edit: drop the oldest preview folders, keeping this one and the last that built.
        if isPreviewBuild { Self.pruneOldPreviewRuns(in: paths.runsRoot, keep: [runDir.lastPathComponent]) }
        let logURL = runDir.appendingPathComponent("log.txt")
        // One resolved string is both the frontend's input prefix and DiagnosticsParser's snapshotDir:
        // the frontend echoes paths exactly as given, so any /var vs /private/var skew breaks mapping.
        let work = paths.caches.appendingPathComponent("Build/\(project.id.uuidString)").resolvingSymlinksInPath()
        let snapshotDir = work.appendingPathComponent("src")
        let object = work.appendingPathComponent("out.o").path
        let output = work.appendingPathComponent("out").path
        let echo: @Sendable (String) -> Void = log

        let sources: [URL]
        var rewritten: (file: String, rewrite: PreviewRewrite)?
        do {
            try fm.createDirectory(at: runDir, withIntermediateDirectories: true)
            fm.createFile(atPath: logURL.path, contents: nil)
            try? fm.removeItem(at: work)
            try fm.createDirectory(at: work, withIntermediateDirectories: true)
            var snapshot: [URL]
            if case .preview(let file, let index) = mode {
                let preview = try store.snapshotPreview(of: projectID, to: snapshotDir, file: file, index: index)
                snapshot = preview.urls
                rewritten = (file, preview.rewrite)
            } else {
                snapshot = try store.snapshotSources(of: projectID, to: snapshotDir, mode: mode)
            }
            if mode.isTests {
                let main = snapshotDir.appendingPathComponent(BuildMode.testMainFileName)
                try GuestTestMain.source().write(to: main, atomically: true, encoding: .utf8)
                snapshot.append(main)
            }
            sources = snapshot
        } catch PreviewSnapshotError.halfTyped(let errors) {
            // Previews build half-typed code unasked, so code that would take this process down never reaches the compiler.
            log("\(errors.count) error(s) found before compiling")
            return Self.early(.compileFailed, nil, projectID: projectID, buildNumber: buildNumber, module: module,
                              footprint: footprintBefore, diagnostics: errors)
        } catch {
            return fail(.setupFailed, BuildMessage(cause: error) { "Snapshot failed: \($0)" }, module: module)
        }
        let env: BuildEnvironment
        do { env = try buildEnvironment(projectSDK: projectSDK, moduleCache: { ModuleCachePath.url(caches: paths.caches, target: target.rawValue, sdkVersion: $0) }) } catch { return fail(.setupFailed, BuildSetupMessage.message(for: error, sdkMissing: Self.sdkMissing), module: module) }
        let plan: PackageBuildPlan
        do {
            plan = try PackageBuildPlan.make(
                imports: ImportScanner.modules(in: sources.compactMap { try? String(contentsOf: $0, encoding: .utf8) }),
                packages: packages.inputs, env: env.packageBuild, cacheRoot: packageBuildsRoot)
        } catch { return fail(.setupFailed, BuildMessage(error: error), module: module) }
        let frontendArgs: [String]
        do {
            frontendArgs = try BuildArgs.frontend(sources: sources, moduleName: module, env: env, output: object,
                                                  importPaths: plan.appImportPaths, extraFlags: plan.appClangFlags,
                                                  settings: project.build, mode: mode)
        } catch { return fail(.setupFailed, BuildMessage(error: error), module: module) }
        let linkArgs = BuildArgs.link(objects: [object] + plan.objectPaths, output: output, env: env, mode: mode)

        // Same sources and toolchain as the last successful build: skip the compiler and reuse its executable.
        let digest = SourceDigest.compute(
            files: sources.compactMap { url in
                (try? Data(contentsOf: url)).map { (String(url.path.dropFirst(snapshotDir.path.count + 1)), $0) }
            },
            salt: digestSalt(module: module, bundleID: project.bundleID, args: frontendArgs + linkArgs)
                + (plan.isEmpty ? [] : ["packages"] + plan.digestSalt))
        // Tests and preview builds never reuse, and never leave their executable for an app build to reuse.
        let reuse = !mode.mayReuseExecutable ? .compile : BuildReuse.decide(digest: digest, last: try? store.lastBuild(projectID), projectDirectory: projectDir,
                                      executableExists: { fm.fileExists(atPath: $0.path) })

        echo("build #\(buildNumber) \(project.name) → module \(module) (run \(runIndex) in this process)")
        echo("target \(env.triple), sdk \(env.sdkVersion); \(project.build.summary)")
        if paths.sdks.sdkVersion(for: target.platform.sdkName) == nil { echo("the SDK doesn't report its version; using \(env.sdkVersion)") }
        var stages: [StageResult] = []
        var phases: [PhaseTiming] = []
        var diagnostics: [Diagnostic] = []
        var guest: GuestPackage?
        var status = BuildStatus.succeeded
        var message: BuildMessage?
        // A test file named like an app file would be a second file of that name in one module: say so plainly.
        if mode.isTests {
            let clashes = TestsRules.nameClashes(appFiles: project.fileOrder, testFiles: (try? store.testFiles(of: projectID)) ?? [])
            if !clashes.isEmpty { status = .compileFailed; diagnostics = clashes }
        }
        // Read once, here: the digest and the export describe the bytes this build used, whatever is edited meanwhile.
        var infoPlist: (data: Data, plist: ProjectInfoPlist)?
        var plistIssues: [any InfoPlistIssue] = []
        do {
            infoPlist = try ProjectRootFile.readInfoPlist(in: projectDir)
            plistIssues = infoPlist?.plist.warnings ?? []
        } catch { status = .compileFailed; plistIssues = [error] }
        for issue in plistIssues.map({ $0.diagnostic(for: .model) }) {
            let line = "\(issue.file ?? ""):\(issue.line): \(issue.severity.rawValue): \(issue.message)"
            appendMarker("=== \(line)\n", to: logURL); echo(line)
        }

        var compileSkipped = false
        var executablePath: String?
        let packageStages = StageCollector()
        if case .reuse(let cached) = reuse, (try? fm.copyItem(at: cached, to: work.appendingPathComponent("out"))) != nil {
            compileSkipped = true
            executablePath = ".build/\(cached.lastPathComponent)"
            echo("sources unchanged since the last successful build: reusing its executable, not compiling")
        } else {
            progress(.frontend)
            if !plan.isEmpty && status == .succeeded {
                switch buildPackages(plan, env: env, runDirectory: runDir, collector: packageStages,
                                     progress: packageProgress, log: echo) {
                case .built: break
                case .failed(let step, let exitCode, let stepLog):
                    status = .dependencyFailed
                    phases.append(PhaseTiming(phase: .frontend, milliseconds: packageStages.milliseconds))
                    message = BuildMessage("\(step.package) failed to compile (not your code).")
                    diagnostics = PackageDiagnostics.diagnostics(log: stepLog, step: step, exitCode: exitCode)
                    echo(message?.model ?? "")
                case .setupFailed(let reason):
                    status = .setupFailed
                    // `PackageBuildRunner` words it in English.
                    message = BuildMessage(user: reason, model: reason)
                    echo(reason)
                }
                stages += packageStages.stages
            }
        }
        if status == .succeeded && !compileSkipped {
            let frontend = Runner.stage("frontend", args: frontendArgs, logURL: logURL, log: echo) { argc, argv, path in
                otc_frontend(argc, argv, path)
            }
            stages.append(frontend)
            // Package compiles count toward "Compiling": they are frontend calls too.
            phases.append(PhaseTiming(phase: .frontend, milliseconds: frontend.milliseconds + packageStages.milliseconds))
            let frontendLog = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
            diagnostics = DiagnosticsParser.parse(log: frontendLog, snapshotDir: snapshotDir.path)
            if mode.isTests { diagnostics = TestsRules.mapDiagnostics(diagnostics) }
            if let rewritten { diagnostics = rewritten.rewrite.mapDiagnostics(diagnostics, file: rewritten.file) }
            if frontend.exitCode != 0 || diagnostics.contains(where: { $0.severity == .error }) {
                status = .compileFailed
                if !diagnostics.contains(where: { $0.severity == .error }) {
                    diagnostics.append(Diagnostic(file: nil, line: 0, column: 0, severity: .error,
                                                  message: "The compiler exited with code \(frontend.exitCode). See log.txt."))
                }
            }
        }

        if status == .succeeded && !compileSkipped {
            if otc_link_can_run_again() == 0 {
                status = .needsRestart; message = Self.relink
            } else {
                progress(.link)
                let link = Runner.stage("link", args: linkArgs, logURL: logURL, log: echo) { argc, argv, path in
                    otc_link(argc, argv, path)
                }
                stages.append(link)
                phases.append(PhaseTiming(phase: .link, milliseconds: link.milliseconds))
                if link.exitCode != 0 {
                    status = otc_link_can_run_again() == 0 ? .needsRestart : .linkFailed
                    message = status == .needsRestart ? Self.relink : BuildMessage("Link failed (code \(String(link.exitCode))). See log.txt.")
                } else if mode.mayReuseExecutable {
                    executablePath = keepExecutable(work.appendingPathComponent("out"), named: module, in: projectDir)
                }
            }
        }

        // Products move into the run directory; packaging reads the copy there.
        if status == .succeeded {
            progress(.package)
            for name in ["out.o", "out"] {
                try? fm.removeItem(at: runDir.appendingPathComponent(name))
                try? fm.copyItem(at: work.appendingPathComponent(name), to: runDir.appendingPathComponent(name))
            }
            // Tests and previews install in their own slots, never over the user's app.
            let spec = GuestSpec(name: module, bundleId: mode.bundleID(for: project.bundleID),
                                 displayName: "\(project.displayName) #\(buildNumber)", buildNumber: buildNumber, target: target, minOS: env.minOS)
            let stamp = mode == .app ? installStamp(project: project, store: store, sources: sources, pins: packages.pins, infoPlist: infoPlist?.data, buildNumber: buildNumber, log: echo) : nil
            if mode == .app, let warning = ProjectAppIcon.load(in: projectDir).buildWarning {
                appendMarker("=== \(warning)\n", to: logURL); echo(warning)
            }
            let packaged = BuildPhaseTimer.measure {
                Result {
                    try GuestPackager().package(executable: runDir.appendingPathComponent("out"), spec: spec,
                                                projectInfoPlist: infoPlist?.plist, assets: store.assetStore(for: projectID).list().map {
                                                    ($0.name, store.assetStore(for: projectID).directory.appendingPathComponent($0.name))
                                                }, resourceBundles: plan.resourceBundles,
                                                frameworks: try testingFrameworks(mode: mode, env: env,
                                                                                  executable: runDir.appendingPathComponent("out")),
                                                into: runDir)
                }
            }
            phases.append(PhaseTiming(phase: .package, milliseconds: packaged.milliseconds))
            switch packaged.value {
            case .success(var g):
                g.stamp = stamp
                guest = g
                let assetNote = (g.assets?.names.isEmpty ?? true) ? "" : " with \(g.assets!.names.count) asset(s), \(g.assets!.totalBytes) bytes"
                let line = "package: \(g.appName).app bundleId=\(g.bundleId) in \(Int(g.milliseconds)) ms\(assetNote)"
                appendMarker("=== \(line)\n", to: logURL); echo(line)
            case .failure(let error):
                appendMarker("=== package FAILED: \(error)\n", to: logURL)
                if let fixable = BuildFailureMapping.diagnostics(for: error) {
                    // A string catalog the project's own files got wrong: reported like a compile error so the agent fixes it.
                    status = .compileFailed; diagnostics = fixable
                    echo(fixable.map { "\($0.file ?? ""): \($0.message)" }.joined(separator: "\n"))
                } else {
                    status = .packageFailed; message = BuildMessage(cause: error) { "Packaging failed: \($0)" }
                    echo(message?.model ?? "")
                }
            }
        }

        let modelDiagnostics = diagnostics + plistIssues.map { $0.diagnostic(for: .model) }
        diagnostics += plistIssues.map { $0.diagnostic(for: .user) }
        if status == .compileFailed {
            echo("\(diagnostics.filter { $0.severity == .error }.count) error(s)")
        }
        let outcome = BuildOutcome(status: status, message: message?.user, modelMessage: message?.model, projectID: projectID, moduleName: module,
                                   buildNumber: buildNumber, phases: phases, diagnostics: diagnostics, guest: guest,
                                   footprintBeforeBytes: footprintBefore,
                                   footprintAfterBytes: Memory.snapshot()?.physFootprint ?? 0,
                                   runIndexInProcess: runIndex, runDirectory: runDir.path,
                                   compileSkipped: compileSkipped,
                                   sourceDigest: status == .succeeded ? digest : nil,
                                   executablePath: status == .succeeded ? executablePath : nil,
                                   compiledPackages: packageStages.compiled.isEmpty ? nil : packageStages.compiled,
                                   modelDiagnostics: plistIssues.isEmpty ? nil : modelDiagnostics)
        write(outcome, stages: stages, to: runDir)
        return outcome
    }

    /// What a tests build's guest carries in `Frameworks/`; nothing for an app build.
    private func testingFrameworks(mode: BuildMode, env: BuildEnvironment, executable: URL) throws -> [URL] {
        guard mode.isTests, let dir = env.testingFrameworksPath.map(URL.init(fileURLWithPath:)) else { return [] }
        let available = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            + env.testingSupportPaths.map(URL.init(fileURLWithPath:))
        return try TestingEmbed.items(executable: Data(contentsOf: executable), available: available)
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Persists the one-line result shown in the project list; failures to persist are logged by the caller's UI only.
    func recordLastBuild(_ outcome: BuildOutcome) {
        guard outcome.runDirectory != nil else { return }  // nothing ran (busy / needs restart / setup)
        let seconds = outcome.phases.reduce(0) { $0 + $1.milliseconds } / 1000
        let summary: String
        switch outcome.status {
        case .succeeded:
            summary = String(localized: "Built #\(String(outcome.buildNumber)) in \(String(format: "%.1f", seconds)) s")
        case .compileFailed: summary = String(localized: "\(outcome.errorCount) errors")
        default: summary = outcome.message ?? outcome.status.rawValue
        }
        try? ProjectStore(root: paths.projectsRoot, rootFiles: ProjectRootFile.agentRootFiles()).saveLastBuild(
            LastBuild(succeeded: outcome.succeeded, finishedAt: Date(), summary: summary,
                      sourceDigest: outcome.sourceDigest, executablePath: outcome.executablePath), for: outcome.projectID)
    }

    /// Everything outside the sources that changes what the compiler or linker would produce. A mismatch only costs
    /// a recompile, so the host app's version, binary and slice folder are all folded in.
    func digestSalt(module: String, bundleID: String, args: [String]) -> [String] {
        return [module, bundleID, target.rawValue, args.joined(separator: "\n")] + toolchainStamps()
    }

    /// The app's version and the stamps of its binary, toolchain resources and frameworks: what a recompile (and, for
    /// packages, a `.swiftmodule` written by a different compiler) depends on beyond the sources.
    func toolchainStamps() -> [String] {
        ToolchainInfo.stamps(info: Bundle.main.infoDictionary ?? [:], executable: Bundle.main.executableURL,
                             resources: paths.resources, frameworks: paths.frameworks)
    }

    /// The stamp Export compares against later. The digest is taken from the source snapshot just before packaging, so
    /// an asset edited while packaging reads as changed afterwards, never as up to date. A failure is logged and
    /// leaves the digest nil, which Export treats as "unknown".
    private func installStamp(project: Project, store: ProjectStore, sources: [URL], pins: [PackagesResolved.Pin], infoPlist: Data?,
                              buildNumber: Int, log: (String) -> Void) -> SnapshotStamp {
        let digest: String?
        do { digest = try InputsDigest.compute(store.buildInputs(for: project, sources: sources, pins: pins, infoPlist: .built(infoPlist))) } catch {
            log("couldn't fingerprint the build inputs: \(error.localizedDescription)")
            digest = nil
        }
        return SnapshotStamp(inputsDigest: digest, buildNumber: buildNumber, builtAt: Date(), projectInfoPlist: infoPlist)
    }

    /// Copies the linked executable to `<project>/.build/<name>` for the next build to reuse. Nil if it can't be kept,
    /// which only means the next build compiles.
    private func keepExecutable(_ executable: URL, named name: String, in projectDir: URL) -> String? {
        let fm = FileManager.default
        let dir = projectDir.appendingPathComponent(".build", isDirectory: true)
        let target = dir.appendingPathComponent(name)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try? fm.removeItem(at: target)
            try fm.copyItem(at: executable, to: target)
            return ".build/\(name)"
        } catch { return nil }
    }

    /// Throws `SDKLocatorError.notInstalled` when the SDK for this target isn't installed.
    /// `moduleCache` maps the resolved SDK version to its cache folder, which is created here.
    func buildEnvironment(projectSDK: String, moduleCache: (String) -> URL) throws -> BuildEnvironment {
        let resolved = resolvedTarget(projectSDK: projectSDK)
        let cache = moduleCache(resolved.sdkVersion)
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        return try paths.toolchain.environment(platform: target.platform, minOS: resolved.minOS, sdkVersion: resolved.sdkVersion,
                                               projectSDK: projectSDK, moduleCache: cache,
                                               compilerID: ToolchainInfo.compilerID(stamps: toolchainStamps()))
    }

    /// The deployment target for this build: the phone's iOS capped at the installed SDK.
    func resolvedTarget(projectSDK: String) -> GuestTarget.Resolved {
        paths.toolchain.resolveTarget(platform: target.platform, deviceOS: deviceOS, projectSDK: projectSDK)
    }

    /// Module names importable from the SDK, so a project can't shadow `SwiftUI` or a system framework.
    func reservedModuleNames(sdkVersion: String) -> Set<String> {
        guard let path = try? paths.toolchain.sdkPath(for: target.platform, projectSDK: sdkVersion) else { return Self.alwaysReserved }
        let sdk = URL(fileURLWithPath: path)
        let fm = FileManager.default
        let frameworks = (try? fm.contentsOfDirectory(atPath: sdk.appendingPathComponent("System/Library/Frameworks").path)) ?? []
        let swiftModules = (try? fm.contentsOfDirectory(atPath: sdk.appendingPathComponent("usr/lib/swift").path)) ?? []
        let names = (frameworks + swiftModules).map { ($0 as NSString).deletingPathExtension }
        return Self.alwaysReserved.union(names)
    }

    private func write(_ outcome: BuildOutcome, stages: [StageResult], to dir: URL) {
        struct Payload: Codable { let outcome: BuildOutcome; let stages: [StageResult]; let osVersion: String }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(Payload(outcome: outcome, stages: stages,
                                                  osVersion: ProcessInfo.processInfo.operatingSystemVersionString)) {
            try? data.write(to: dir.appendingPathComponent("result.json"), options: .atomic)
        }
        FileManager.default.createFile(atPath: dir.appendingPathComponent("DONE").path, contents: Data())
    }
}
