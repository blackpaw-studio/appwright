import Foundation
import Observation

/// State behind Settings' Clear Cache row.
@MainActor @Observable
public final class CacheClearModel {
    public enum Report: Equatable, Sendable {
        case cleared(freed: Int64, isComplete: Bool)
        /// A build took the lock first: nothing was removed.
        case buildRunning
    }

    /// Nil until first worked out.
    public private(set) var size: Int64?
    public private(set) var isClearing = false
    /// The last clear's outcome, until dismissed.
    public var report: Report?
    private var isBuildRunning = false

    public var canClear: Bool { !isClearing && !isBuildRunning && (size ?? 0) > 0 }

    @ObservationIgnored private let cache: AppCache
    @ObservationIgnored private let toolchain: ToolchainGate
    /// Drops a size that a later measurement or a clear has overtaken.
    @ObservationIgnored private var generation = 0

    public init(cache: AppCache, toolchain: ToolchainGate) {
        self.cache = cache
        self.toolchain = toolchain
    }

    public func refresh() async {
        isBuildRunning = toolchain.isBusy()
        generation += 1
        let current = generation
        let cache = cache
        let measured = await Task.detached(priority: .utility) { cache.size() }.value
        if current == generation { size = measured }
    }

    /// Removes the caches while holding the build lock, so no build starts halfway through.
    public func clear() async {
        guard !isClearing else { return }
        isClearing = true
        report = nil
        let cache = cache, toolchain = toolchain
        let result = await Task.detached(priority: .userInitiated) { () -> CacheClearResult? in
            var result: CacheClearResult?
            _ = toolchain.runExclusive { result = cache.clear() }
            return result
        }.value
        await refresh()
        isClearing = false
        report = result.map { .cleared(freed: $0.freed, isComplete: $0.isComplete) } ?? .buildRunning
    }

    /// A build started or ended, or the compiler's lock changed hands. The state is read now, so the order the
    /// notices arrive in doesn't matter.
    public func buildStateChanged() { isBuildRunning = toolchain.isBusy() }
}
