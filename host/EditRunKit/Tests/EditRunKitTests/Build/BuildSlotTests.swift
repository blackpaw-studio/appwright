import Testing
@testable import EditRunKit

@Suite struct BuildSlotTests {
    /// A slot plus a stream that yields each time a foreground build starts waiting, so tests never sleep or poll.
    private struct Fixture {
        let slot: BuildSlot
        private let waits: AsyncStream<Void>

        init() {
            let (waits, continuation) = AsyncStream.makeStream(of: Void.self)
            self.waits = waits
            slot = BuildSlot(onForegroundWait: { continuation.yield() })
        }

        /// Starts a foreground acquire and returns once it is queued behind the preview build.
        func startWaitingForeground() async -> Task<BuildSlot.Acquisition, Never> {
            let waiter = Task { await slot.acquire(.foreground) }
            for await _ in waits { break }
            return waiter
        }
    }

    @Test(.timeLimit(.minutes(1))) func foregroundWaitsForAPreviewBuildToFinish() async throws {
        let fixture = Fixture()
        let preview = try #require(await fixture.slot.acquire(.preview).lease)
        let (events, log) = AsyncStream.makeStream(of: String.self)

        let waiter = await fixture.startWaitingForeground()
        let build = Task {
            let acquisition = await waiter.value
            log.yield("foreground starts")
            log.finish()
            return acquisition
        }
        #expect(await fixture.slot.acquire(.preview) == .busy)
        log.yield("preview ends")
        await fixture.slot.release(preview)

        #expect(await build.value.lease != nil)
        #expect(await events.reduce(into: []) { $0.append($1) } == ["preview ends", "foreground starts"])
    }

    @Test func foregroundAgainstForegroundIsBusyUntilReleased() async throws {
        let slot = BuildSlot()
        let first = try #require(await slot.acquire(.foreground).lease)

        #expect(await slot.acquire(.foreground) == .busy)

        await slot.release(first)
        #expect(await slot.acquire(.foreground).lease != nil)
    }

    @Test(arguments: [BuildSlot.Kind.foreground, .preview])
    func previewNeverTakesAHeldSlot(holder: BuildSlot.Kind) async throws {
        let slot = BuildSlot()
        let held = try #require(await slot.acquire(holder).lease)

        #expect(await slot.acquire(.preview) == .busy)

        await slot.release(held)
        #expect(await slot.acquire(.preview).lease != nil)
    }

    @Test(.timeLimit(.minutes(1))) func previewNeverJumpsAWaitingForegroundBuild() async throws {
        let fixture = Fixture()
        let preview = try #require(await fixture.slot.acquire(.preview).lease)
        let waiter = await fixture.startWaitingForeground()

        #expect(await fixture.slot.acquire(.preview) == .busy)
        await fixture.slot.release(preview)
        // The waiter may not have resumed yet; the slot must already be its own.
        #expect(await fixture.slot.acquire(.preview) == .busy)

        let foreground = try #require(await waiter.value.lease)
        await fixture.slot.release(foreground)
        #expect(await fixture.slot.acquire(.preview).lease != nil)
    }

    @Test(.timeLimit(.minutes(1))) func cancelledWaiterFreesItsPlace() async throws {
        let fixture = Fixture()
        let preview = try #require(await fixture.slot.acquire(.preview).lease)
        let cancelled = await fixture.startWaitingForeground()

        cancelled.cancel()
        #expect(await cancelled.value == .cancelled)

        let next = await fixture.startWaitingForeground()
        await fixture.slot.release(preview)
        #expect(await next.value.lease != nil)
    }

    @Test(.timeLimit(.minutes(1))) func taskCancelledBeforeItWaitsNeverTakesAPlace() async throws {
        let fixture = Fixture()
        let preview = try #require(await fixture.slot.acquire(.preview).lease)

        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await fixture.slot.acquire(.foreground)
        }
        #expect(await cancelled.value == .cancelled)

        let next = await fixture.startWaitingForeground()
        await fixture.slot.release(preview)
        #expect(await next.value.lease != nil)
    }

    @Test(.timeLimit(.minutes(1))) func twoWaitersGiveOneWinnerAndOneBusy() async throws {
        let fixture = Fixture()
        let preview = try #require(await fixture.slot.acquire(.preview).lease)

        let first = await fixture.startWaitingForeground()
        #expect(await fixture.slot.acquire(.foreground) == .busy)

        await fixture.slot.release(preview)
        #expect(await first.value.lease != nil)
    }

    @Test func releasingTwiceDoesNotFreeTheNextBuild() async throws {
        let slot = BuildSlot()
        let first = try #require(await slot.acquire(.foreground).lease)
        await slot.release(first)
        _ = try #require(await slot.acquire(.foreground).lease)

        await slot.release(first)

        #expect(await slot.acquire(.preview) == .busy)
    }
}
