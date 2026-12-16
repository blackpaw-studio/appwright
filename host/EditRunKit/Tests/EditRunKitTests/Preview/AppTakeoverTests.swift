import Testing
@testable import EditRunKit

@MainActor @Suite struct AppTakeoverTests {
    @Test func everyRegisteredOwnerHearsEachAnnouncement() {
        let takeover = AppTakeover()
        let first = Listener(), second = Listener()
        takeover.register(first) { $0.heard += 1 }
        takeover.register(second) { $0.heard += 1 }

        takeover.announce()
        takeover.announce()

        #expect(first.heard == 2 && second.heard == 2)
    }

    @Test func anOwnerThatIsGoneIsNotHeldAliveOrCalled() {
        let takeover = AppTakeover()
        weak var gone: Listener?
        do {
            let listener = Listener()
            gone = listener
            takeover.register(listener) { $0.heard += 1 }
        }
        takeover.announce()
        #expect(gone == nil)
    }

    @Test func anOwnerCanLeaveBeforeItIsDeallocated() {
        let takeover = AppTakeover()
        let listener = Listener()
        takeover.register(listener) { $0.heard += 1 }
        takeover.unregister(listener)
        takeover.announce()
        #expect(listener.heard == 0)
    }

    // MARK: With a driver

    /// A preview that Run's build keeps waiting finds the compiler free the moment Run's build ends, and would
    /// otherwise build and launch over the app Run has just opened.
    @Test func aPreviewWaitingBehindRunNeverTriesAgainOrLaunches() async throws {
        let f = try PreviewDriverFixture()
        let takeover = AppTakeover()
        takeover.register(f.driver) { $0.appTookOver() }
        f.driver.open(f.file("One"))
        try await f.until("the first try") { f.builder.isBuilding }
        f.builder.finish(.busy)
        try await f.until("the wait") { f.clock.sleeping == 1 }

        takeover.announce() // Run starts its build
        f.clock.advance(by: PreviewTiming.busyRetryDelay)
        try await f.until("the build to be given up") { f.driver.state.build == nil }
        takeover.announce() // Run's build ended and it launches

        #expect(f.builder.targets.count == 1)
        #expect(f.log.contains { $0.hasPrefix("launch") } == false)
    }

    @Test func aPreviewBuildingWhenRunStartsNeverLaunchesWhenItFinishes() async throws {
        let f = try PreviewDriverFixture()
        let takeover = AppTakeover()
        takeover.register(f.driver) { $0.appTookOver() }
        f.driver.open(f.file("One"))
        try await f.until("the build") { f.builder.isBuilding }

        takeover.announce()
        f.builder.finish(.built("late"))
        try await f.until("the build to be settled") { f.driver.state.build == nil }

        #expect(f.log.contains { $0.hasPrefix("launch") } == false)
        #expect(f.driver.state.pane == nil)
    }

    private final class Listener { var heard = 0 }
}
