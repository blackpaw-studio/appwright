import Foundation
import Testing
@testable import EditRunKit

@Suite struct AgentWorkTests {
    private let mine = UUID(), other = UUID()

    private func work(_ project: UUID, running: Bool = false, wrappingUp: Bool = false, waiting: Bool = false) -> AgentWork {
        AgentWork(projectID: project, isRunning: running, isWrappingUp: wrappingUp, isWaiting: waiting)
    }

    @Test func idleAgentsHoldNoPreviewBack() {
        #expect(!AgentWork.holdsPreview(of: mine, []))
        #expect(!AgentWork.holdsPreview(of: mine, [work(mine), work(other)]))
    }

    /// Projects share the compiler and the one guest.
    @Test func anAgentRunningInAnyProjectHoldsThePreview() {
        #expect(AgentWork.holdsPreview(of: mine, [work(mine, running: true)]))
        #expect(AgentWork.holdsPreview(of: mine, [work(mine), work(other, running: true)]))
    }

    /// Between a request's end and the launch or follow-up that closes its turn, nothing runs, but the turn isn't over.
    @Test func aTurnThatIsWrappingUpStillHoldsIt() {
        #expect(AgentWork.holdsPreview(of: mine, [work(mine, wrappingUp: true)]))
        #expect(AgentWork.holdsPreview(of: mine, [work(other, wrappingUp: true)]))
    }

    /// A question left from before a relaunch locks its own project's editor. It uses neither the compiler nor the guest,
    /// and may never be answered, so it must not stop other projects' previews for good.
    @Test func aWaitingQuestionHoldsOnlyItsOwnProjectsPreview() {
        #expect(AgentWork.holdsPreview(of: mine, [work(mine, waiting: true)]))
        #expect(!AgentWork.holdsPreview(of: mine, [work(other, waiting: true)]))
    }

    /// A live request that waits (for answers, the network or the app on its sheet) is still running, perhaps for hours.
    @Test func aRunningAgentThatWaitsHoldsOnlyItsOwnProjectsPreview() {
        #expect(AgentWork.holdsPreview(of: mine, [work(mine, running: true, waiting: true)]))
        #expect(!AgentWork.holdsPreview(of: mine, [work(other, running: true, waiting: true)]))
    }

    /// One parked agent hides neither another at work nor its own turn's closing launch.
    @Test func aWaitingAgentDoesNotExcuseTheRest() {
        #expect(AgentWork.holdsPreview(of: mine, [work(other, running: true, waiting: true), work(UUID(), running: true)]))
        #expect(AgentWork.holdsPreview(of: mine, [work(other, running: true, wrappingUp: true, waiting: true)]))
    }
}
