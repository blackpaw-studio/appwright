import Foundation

/// The builds under way, counted from before they download packages, which the compiler's lock doesn't cover. One
/// process-wide lock decides between a build and whoever needs there to be none, so neither can slip past the other.
/// Nothing here waits.
public final class BuildActivity: @unchecked Sendable {
    public static let app = BuildActivity()

    private let lock = NSLock()
    private var builds = 0
    private var isExclusive = false
    private var handler: (@Sendable () -> Void)?

    public init() {}

    /// Runs `handler` each time a build starts or ends.
    public func onChange(_ handler: @escaping @Sendable () -> Void) { lock.withLock { self.handler = handler } }

    /// Counts a build until `endBuild`; false, without counting it, while the gate is in use.
    public func beginBuild() -> Bool {
        let began = lock.withLock {
            guard !isExclusive else { return false }
            builds += 1
            return true
        }
        if began { notify() }
        return began
    }

    public func endBuild() {
        lock.withLock { builds -= 1 }
        notify()
    }

    /// `toolchain`, also busy while any build is under way, and keeping new ones out while it runs.
    public func gate(over toolchain: ToolchainGate) -> ToolchainGate {
        ToolchainGate(isBusy: { self.lock.withLock { self.builds > 0 } || toolchain.isBusy() },
                      runExclusive: { body in
                          let claimed = self.lock.withLock {
                              guard self.builds == 0, !self.isExclusive else { return false }
                              self.isExclusive = true
                              return true
                          }
                          guard claimed else { return false }
                          defer { self.lock.withLock { self.isExclusive = false } }
                          return toolchain.runExclusive(body)
                      })
    }

    private func notify() { lock.withLock { handler }?() }
}
