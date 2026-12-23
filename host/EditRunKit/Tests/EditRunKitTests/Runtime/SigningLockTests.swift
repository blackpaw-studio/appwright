import Testing
import Foundation
import os
@testable import EditRunKit

@Suite struct SigningLockTests {
    /// A Run (async) and an export (blocking) take turns, whoever comes first, however long the holder is suspended.
    @Test func asyncAndBlockingHoldersNeverOverlap() async {
        let lock = SigningLock()
        let state = OSAllocatedUnfairLock(initialState: (inside: 0, overlapped: false, finished: 0))
        @Sendable func enter() { state.withLock { $0.inside += 1; if $0.inside > 1 { $0.overlapped = true } } }
        @Sendable func leave() { state.withLock { $0.inside -= 1; $0.finished += 1 } }
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<40 {
                group.addTask {
                    if index.isMultiple(of: 2) {
                        await lock.withLock { enter(); await Task.yield(); leave() }
                    } else {
                        await withCheckedContinuation { continuation in
                            DispatchQueue.global().async {
                                lock.withLockBlocking { enter(); leave() }
                                continuation.resume()
                            }
                        }
                    }
                }
            }
        }
        #expect(state.withLock { $0.finished } == 40)
        #expect(!state.withLock { $0.overlapped })
    }

    @Test func aThrowingHolderReleasesTheLock() async {
        struct Failure: Error {}
        let lock = SigningLock()
        await #expect(throws: Failure.self) { try await lock.withLock { throw Failure() } }
        #expect(throws: Failure.self) { try lock.withLockBlocking { throw Failure() } }
        #expect(lock.withLockBlocking { true })
    }
}
