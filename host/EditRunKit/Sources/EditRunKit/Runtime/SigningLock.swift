import Foundation

/// Lets one signing run at a time. ZSign keeps its log in a process-wide global with no locking of its own, so a Run and
/// an export must never sign together.
public final class SigningLock: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 1)

    public init() {}

    /// For a job that is already off the main thread. Never call it on the main thread: a Run holds the lock while
    /// LiveContainer finishes on the main queue.
    public func withLockBlocking<T>(_ body: () throws -> T) rethrows -> T {
        semaphore.wait()
        defer { semaphore.signal() }
        return try body()
    }

    /// Waits without blocking the caller's actor.
    public func withLock<T>(isolation: isolated (any Actor)? = #isolation, _ body: () async throws -> T) async rethrows -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { [semaphore] in
                semaphore.wait()
                continuation.resume()
            }
        }
        defer { semaphore.signal() }
        return try await body()
    }
}
