import Foundation
import Testing
@testable import EditRunKit

@Suite struct BuildActivityTests {
    private let activity = BuildActivity()

    @Test func aBuildCannotStartWhileTheGateIsInUse() {
        var began = true
        #expect(activity.gate(over: .unguarded).runExclusive { began = activity.beginBuild() })
        #expect(!began)
        #expect(activity.beginBuild())
    }

    @Test func theGateStaysShutUntilEveryBuildHasEnded() {
        let gate = activity.gate(over: .unguarded)
        #expect(activity.beginBuild())
        #expect(activity.beginBuild())
        activity.endBuild()
        var ran = false
        #expect(gate.isBusy())
        #expect(!gate.runExclusive { ran = true })
        #expect(!ran)
        activity.endBuild()
        #expect(!gate.isBusy())
        #expect(gate.runExclusive { ran = true })
        #expect(ran)
    }

    @Test func theGateStaysShutWhileSomethingElseHoldsTheCompiler() {
        let gate = activity.gate(over: ToolchainGate(isBusy: { true }, runExclusive: { _ in false }))
        #expect(gate.isBusy())
        #expect(!gate.runExclusive {})
        #expect(activity.beginBuild())
    }

    @Test func saysWhenBuildsStartAndEnd() {
        let changes = Counter()
        activity.onChange { changes.add() }
        #expect(activity.beginBuild())
        activity.endBuild()
        #expect(changes.value == 2)
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        func add() { lock.withLock { count += 1 } }
    }
}
