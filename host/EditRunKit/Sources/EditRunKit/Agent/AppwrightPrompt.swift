import AgentKit

/// The agent's system prompt in Appwright: AgentKit's default plus what only this app knows about a project's files.
/// English: the model reads it.
public enum AppwrightPrompt {
    public static func system(webSearch: Bool, build: AgentPrompt.BuildContext = .unspecified,
                              editsEntitlements: Bool = ProjectRootFile.agentEditsEntitlements) -> String {
        AgentPrompt.system(webSearch: webSearch, build: build) + "\n\n" + projectFiles(editsEntitlements: editsEntitlements)
    }

    public static var config: AgentPromptConfig {
        AgentPromptConfig(system: { system(webSearch: $0, build: $1) })
    }

    /// For the eval: AgentKit's `EvalRunner` always uses its default prompt, so the paragraph is added on the way out.
    public static func evalBackend(_ base: any AgentBackend) -> any AgentBackend {
        AppendingBackend(base: base, addition: "\n\n" + projectFiles(editsEntitlements: ProjectRootFile.agentEditsEntitlements))
    }

    private static func projectFiles(editsEntitlements: Bool) -> String {
        let protected = InfoPlistMerge.protectedKeys.keys.sorted().joined(separator: ", ")
        let lines = [
            "Project files:",
            "- Info.plist at the project root holds extra or overriding Info.plist keys, as an XML dictionary. Use write_file, and only when the app needs a key. Appwright sets these keys itself and ignores them there, with a build warning: \(protected).",
            "- Permission usage strings (NS…UsageDescription), background modes and URL schemes in it take effect only in an exported app: inside Appwright, iOS reads them from Appwright. The running app sees the other keys through Bundle.main.",
            "- A project can declare UISupportedExternalAccessoryProtocols in it.",
            "- AppIcon.png at the project root, when there is one, is the app icon and overrides set_app_icon. You can't read or change it.",
        ] + (editsEntitlements ? [
            "- App.entitlements at the project root holds entitlements, as an XML dictionary of booleans, strings, arrays and dictionaries. An app running inside Appwright has Appwright's entitlements instead, so these take effect only in an exported app, where the signer that installs it may drop some or rename App Group IDs.",
        ] : [])
        return lines.joined(separator: "\n")
    }
}

private struct AppendingBackend: AgentBackend {
    let base: any AgentBackend
    let addition: String

    func turn(system: String, messages: [AgentMessage], tools: [ToolSpec],
              onDelta: @Sendable (AgentDelta) -> Void) async throws -> AgentTurn {
        try await base.turn(system: system + addition, messages: messages, tools: tools, onDelta: onDelta)
    }

    func turn(system: String, messages: [AgentMessage], tools: [ToolSpec], dropMismatchedThinking: Bool,
              onDelta: @Sendable (AgentDelta) -> Void) async throws -> AgentTurn {
        try await base.turn(system: system + addition, messages: messages, tools: tools,
                            dropMismatchedThinking: dropMismatchedThinking, onDelta: onDelta)
    }
}
