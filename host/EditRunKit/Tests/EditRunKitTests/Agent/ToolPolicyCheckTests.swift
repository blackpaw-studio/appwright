import Testing
import AgentKit

/// One tool list over the provider's strict-tool limits breaks every request, so the app runs its own policy through
/// AgentKit's check. Appwright offers every tool: `AgentChatSession` passes no policy, so its chats run `.default`.
@Suite struct ToolPolicyCheckTests {
    static let appwrightPolicy = ToolPolicy.default

    @Test func appwrightsPolicyFitsEveryToolList() {
        #expect(StrictToolCheck.problems(for: Self.appwrightPolicy) == [])
    }
}
