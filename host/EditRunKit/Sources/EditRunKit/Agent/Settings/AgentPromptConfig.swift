import Foundation

/// The instructions an app gives the agent. Each app supplies its own; the defaults are Appwright's, unchanged.
public struct AgentPromptConfig: Sendable {
    /// The system prompt for a new thread, given whether web search is offered and what the project builds for.
    public var system: @Sendable (_ webSearch: Bool, _ build: AgentPrompt.BuildContext) -> String
    /// Appended to the system prompt when the device can't build yet.
    public var buildUnavailableNote: String
    /// Appended to the system prompt for a model without image input.
    public var noImagesLine: String
    /// Opens the first message of a seeded chat, before the user's description of the app.
    public var seedLead: String

    public init(system: @escaping @Sendable (_ webSearch: Bool, _ build: AgentPrompt.BuildContext) -> String
                    = { AgentPrompt.system(webSearch: $0, build: $1) },
                buildUnavailableNote: String = AgentPrompt.buildUnavailableNote,
                noImagesLine: String = AgentRunner.noImagesLine,
                seedLead: String = "Build this iOS app:") {
        self.system = system
        self.buildUnavailableNote = buildUnavailableNote
        self.noImagesLine = noImagesLine
        self.seedLead = seedLead
    }
}
