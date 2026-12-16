import Testing
@testable import EditRunKit

/// What presenting a sheet right after another one's dismissal waits for.
@MainActor @Suite struct PresentationIdleTests {
    @Test func itReturnsAtOnceWhenNothingIsPresented() async {
        var pauses = 0
        await PresentationIdle.wait(isPresentingAnything: { false }, pause: { pauses += 1 })
        #expect(pauses == 0)
    }

    @Test func itWaitsForWhatIsGoingDown() async {
        var presenting = true
        var pauses = 0
        await PresentationIdle.wait(isPresentingAnything: { presenting }, pause: {
            pauses += 1
            if pauses == 3 { presenting = false }
        })
        #expect(pauses == 3)
    }

    @Test func itGivesUpWhenSomethingStaysUp() async {
        var pauses = 0
        await PresentationIdle.wait(isPresentingAnything: { true }, pause: { pauses += 1 })
        #expect(pauses == PresentationIdle.maxPauses)
    }

    @Test func itStopsWaitingWhenNothingIsNeededAnyMore() async {
        var needed = true
        var pauses = 0
        await PresentationIdle.wait(while: { needed }, isPresentingAnything: { true }, pause: {
            pauses += 1
            needed = false
        })
        #expect(pauses == 1)
    }

    @Test func aCancelledWaitEndsAtOnce() async {
        var pauses = 0
        let waiting = Task { @MainActor in
            await PresentationIdle.wait(isPresentingAnything: { true }, pause: { pauses += 1; await Task.yield() })
        }
        waiting.cancel()
        await waiting.value
        #expect(pauses == 0)
    }
}
