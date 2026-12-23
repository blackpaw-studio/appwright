import EditRunKit
import SwiftUI

// The stage 1–2 spike screen (Lab). A developer screen, so it stays English (scripts/l10n/scope.py).

@MainActor
final class RunModel: ObservableObject {
    enum Phase { case ready, running }

    @Published var config: RunConfig { didSet { store.save(config) } }
    @Published var log = ""
    @Published var phase = Phase.ready
    @Published var resultURL: URL?
    /// Built on tap, not at run end.
    @Published var runsArchiveURL: URL?
    @Published var isSharingRuns = false

    private let runner: Runner
    private let exporter: RunsExporter
    private let store: RunChoiceStore

    init(runner: Runner = .live(), store: RunChoiceStore = RunChoiceStore(defaults: .standard)) {
        self.runner = runner
        self.exporter = .live(documents: runner.documents)
        self.store = store
        self.config = store.load()
    }

    /// Repeat runs in one process are allowed (Gate 0); note result.json's ledger peak is
    /// process-lifetime, so use footprintAfterBytes for per-run comparisons.
    func start(_ config: RunConfig, exitWhenDone: Bool = false) {
        guard phase == .ready else { return }
        phase = .running
        log = "run \(config.sample.rawValue) target=\(config.target.rawValue) cache=\(config.cache.rawValue)\n"
        let runner = self.runner
        let buildNumber = store.nextBuildNumber()
        Thread.detachNewThread { [weak self] in
            let result = runner.run(config, buildNumber: buildNumber) { line in
                Task { @MainActor in self?.log += line + "\n" }
            }
            Task { @MainActor in
                guard let self else { return }
                self.log += result.succeeded ? "OK: \(result.outputBytes ?? 0) bytes\n" : "FAILED (see log.txt)\n"
                let runDirectory = URL(fileURLWithPath: result.runDirectory)
                self.resultURL = runDirectory.appendingPathComponent("result.json")
                self.phase = .ready
                if exitWhenDone { exit(0) }
            }
        }
    }

    func runSpawnProbe() {
        let result = SpawnProbe.run()
        log += "spawn probe: rc=\(result.spawnReturn) \(result.spawnErrno) child=\(result.childExitStatus.map(String.init) ?? "-")\n"
    }

    /// Gate 0: N compiles of the macros sample in this process; see Gate0.swift.
    func startGate0(_ gate0: Gate0, exitWhenDone: Bool = false) {
        guard phase == .ready else { return }
        phase = .running
        log = "gate0 \(gate0.count)x macros target=\(gate0.target.rawValue)\n"
        Thread.detachNewThread { [weak self] in
            _ = gate0.run { line in
                Task { @MainActor in self?.log += line + "\n" }
            }
            Task { @MainActor in
                self?.phase = .ready
                if exitWhenDone { exit(0) }
            }
        }
    }

    func shareAllRuns() {
        do {
            runsArchiveURL = try exporter.makeArchive()
            isSharingRuns = true
        } catch RunsExporter.ExportError.noRuns {
            log += "no runs to share yet\n"
        } catch {
            log += "export failed: \(error)\n"
        }
    }
}

struct ContentView: View {
    /// Set when presented as the Lab from the editor; shows a Done button.
    var onDone: (() -> Void)?
    @StateObject private var model = RunModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            Form {
                Section("Runestone (stage 3 lab)") {
                    RunestoneLabView().frame(height: 220)
                }
                Section("Compile") {
                    Picker("Sample", selection: $model.config.sample) {
                        ForEach(RunConfig.Sample.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    #if targetEnvironment(simulator)
                    Picker("Target", selection: $model.config.target) {
                        ForEach(RunConfig.Target.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    #else
                    LabeledContent("Target", value: RunConfig.Target.ios.rawValue)
                    #endif
                    Picker("Module cache", selection: $model.config.cache) {
                        ForEach(RunConfig.Cache.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    Toggle("Per-build bundle ID (.b<N>)", isOn: Binding(
                        get: { model.config.bundleIdMode == .perBuild },
                        set: { model.config.bundleIdMode = $0 ? .perBuild : .fixed }))
                    runButton
                    Button("Gate 0: 10× macros") {
                        model.startGate0(Gate0(runner: .live(), target: model.config.target, count: Gate0.defaultRuns))
                    }
                    Button("Spawn probe") { model.runSpawnProbe() }
                }
                .disabled(model.phase != .ready)
                Section("Results") {
                    if let url = model.resultURL { ShareLink("Share result.json", item: url) }
                    Button("Share all runs (.zip)") { model.shareAllRuns() }
                }
                Section("Log") {
                    Text(model.log).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                }
            }
            .navigationTitle("Appwright")
            .toolbar {
                if let onDone {
                    ToolbarItem(placement: .confirmationAction) { Button("Done", action: onDone) }
                }
            }
        }
        .sheet(isPresented: $model.isSharingRuns) {
            if let url = model.runsArchiveURL {
                ActivitySheet(items: [url]) { _, _, _ in model.isSharingRuns = false }
            }
        }
        .task {
            Gate0.incompleteRunMessages(documents: Runner.live().documents).forEach { model.log += $0 + "\n" }
            #if DEBUG
            if let gate0 = Gate0.fromLaunchArguments(DebugLaunch.arguments, runner: .live()) {
                model.startGate0(gate0, exitWhenDone: true)
            } else if let testsE2E = TestsE2E.fromLaunchArguments(DebugLaunch.arguments) {
                await testsE2E.run()
                exit(0)
            } else if let config = RunConfig.fromLaunchArguments(DebugLaunch.arguments) {
                model.config = config
                // -stay keeps the app open afterwards (shows the post-run UI state).
                model.start(config, exitWhenDone: !DebugLaunch.arguments.contains("-stay"))
            }
            #endif
        }
    }

    @ViewBuilder private var runButton: some View {
        switch model.phase {
        case .ready:
            Button("Compile + link") { model.start(model.config) }
        case .running:
            Button("Running…") {}.disabled(true)
        }
    }
}
