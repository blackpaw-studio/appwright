import Foundation
import Testing
@testable import EditRunKit

@MainActor @Suite struct CacheClearModelTests {
    /// A build lock the test holds or lets go of.
    final class Lock: @unchecked Sendable {
        private let mutex = NSLock()
        private var held = false
        var isHeld: Bool {
            get { mutex.withLock { held } }
            set { mutex.withLock { held = newValue } }
        }

        var gate: ToolchainGate {
            ToolchainGate(isBusy: { self.isHeld }, runExclusive: { body in
                guard !self.isHeld else { return false }
                self.isHeld = true
                defer { self.isHeld = false }
                body()
                return true
            })
        }
    }

    let fixture: CacheFixture
    let lock = Lock()

    init() throws { fixture = try CacheFixture() }

    private func model() -> CacheClearModel { CacheClearModel(cache: fixture.cache(), toolchain: lock.gate) }

    @Test func offersToClearOnceItKnowsThereIsSomething() async throws {
        try fixture.file("Build/a", bytes: 8)
        let model = model()
        #expect(!model.canClear)
        await model.refresh()
        #expect(model.size == 8)
        #expect(model.canClear)
    }

    @Test func isOffWhenThereIsNothingToClear() async {
        let model = model()
        await model.refresh()
        #expect(model.size == 0)
        #expect(!model.canClear)
    }

    @Test func isOffWhileABuildRuns() async throws {
        try fixture.file("Build/a")
        let model = model()
        await model.refresh()
        lock.isHeld = true
        model.buildStateChanged()
        #expect(!model.canClear)
        lock.isHeld = false
        model.buildStateChanged()
        #expect(model.canClear)
    }

    @Test func knowsAboutABuildAlreadyRunning() async throws {
        try fixture.file("Build/a")
        lock.isHeld = true
        let model = model()
        await model.refresh()
        #expect(!model.canClear)
    }

    /// A build holds its slot while it downloads packages, before it takes the compiler.
    @Test func aBuildThatHasNotReachedTheCompilerStillKeepsTheCache() async throws {
        try fixture.file("Build/a")
        let activity = BuildActivity()
        let model = CacheClearModel(cache: fixture.cache(), toolchain: activity.gate(over: lock.gate))
        await model.refresh()
        #expect(activity.beginBuild())
        model.buildStateChanged()
        #expect(!model.canClear)
        await model.clear()
        #expect(model.report == .buildRunning)
        #expect(fixture.exists("Build/a"))
        activity.endBuild()
        model.buildStateChanged()
        #expect(model.canClear)
    }

    @Test func clearingSaysWhatWasFreedAndUpdatesTheSize() async throws {
        try fixture.file("Build/a", bytes: 8)
        let model = model()
        await model.refresh()
        await model.clear()
        #expect(model.report == .cleared(freed: 8, isComplete: true))
        #expect(model.size == 0)
        #expect(!model.isClearing)
    }

    @Test func deletesNothingWhenABuildTookTheLockFirst() async throws {
        try fixture.file("Build/a")
        let model = model()
        await model.refresh()
        lock.isHeld = true
        await model.clear()
        #expect(model.report == .buildRunning)
        #expect(fixture.exists("Build/a"))
        #expect(!model.isClearing)
    }

    @Test func whileClearingItHoldsTheLockAndASecondClearDoesNotStart() async throws {
        try fixture.file("Build/a")
        let files = PausingCacheFiles()
        let model = CacheClearModel(cache: fixture.cache(files: files), toolchain: lock.gate)
        await model.refresh()
        let first = Task { await model.clear() }
        await files.waitUntilRemoving()
        #expect(model.isClearing)
        #expect(!model.canClear)
        #expect(lock.isHeld)
        await model.clear()
        #expect(model.report == nil)
        files.resume()
        await first.value
        #expect(files.removals == 1)
        #expect(!lock.isHeld)
    }
}

/// Holds the first removal until `resume`, so a test can look at a clear halfway through.
final class PausingCacheFiles: CacheFiles, @unchecked Sendable {
    private let live = LiveCacheFiles()
    private let gate = DispatchSemaphore(value: 0)
    private let started = AsyncStream<Void>.makeStream()
    private let lock = NSLock()
    private var count = 0
    var removals: Int { lock.withLock { count } }

    func contents(of directory: URL) -> [URL] { live.contents(of: directory) }
    func info(of url: URL) -> CacheFileInfo? { live.info(of: url) }
    func removeEmptyDirectory(_ url: URL) { live.removeEmptyDirectory(url) }

    func remove(_ url: URL) throws {
        lock.withLock { count += 1 }
        started.continuation.yield()
        gate.wait()
        try live.remove(url)
    }

    func waitUntilRemoving() async { for await _ in started.stream { return } }
    func resume() { gate.signal() }
}
