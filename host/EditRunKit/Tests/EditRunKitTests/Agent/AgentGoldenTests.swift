import Testing
import Foundation
@testable import EditRunKit

/// Characterization of what the agent sends before AgentKit's settings exist: the tool requests and the prompt text,
/// for every web-search × build combination. A diff here means the model sees something different.
/// To record (only for a deliberate change): `GOLDEN_RECORD=1 swift test --filter AgentGoldenTests`.
@MainActor
@Suite struct AgentGoldenTests {
    static let messages = [AgentMessage(role: .user, content: [.text("Build a tip calculator")])]
    static let openAIModel = ModelMetadataTable.resolve(provider: .openai, id: "gpt-5.5")

    private static func tools(_ request: URLRequest) throws -> String {
        let body = try JSONValue.parse(try #require(request.httpBody))
        return try #require(body["tools"]).serialized()
    }

    @Test func encodedToolRequestsAreUnchanged() throws {
        var entries: [String] = []
        for provider in ["claude", "openai"] {
            for c in GoldenFile.combinations {
                let specs = AgentTools.specs(webSearch: c.webSearch, buildAvailable: c.buildAvailable)
                let request = provider == "claude"
                    ? try ClaudeRequest.make(apiKey: "sk-ant-GOLDEN", model: .opus, system: "SYS", messages: Self.messages, tools: specs)
                    : try OpenAIChatRequest.make(endpoint: .openAI, apiKey: "sk-oa-GOLDEN", model: Self.openAIModel, system: "SYS",
                                                 messages: Self.messages, tools: specs)
                let key = "\(provider) \(GoldenFile.title(webSearch: c.webSearch, buildAvailable: c.buildAvailable))"
                entries.append("  \(JSONValue.string(key).serialized()): \(try Self.tools(request))")
            }
        }
        let actual = "{\n" + entries.joined(separator: ",\n") + "\n}\n"
        _ = try JSONValue.parse(actual) // the fixture stays valid JSON
        try GoldenFile.check(actual, against: "tool-request-golden.json")
    }

    @Test func promptTextIsUnchanged() throws {
        var parts = GoldenFile.combinations.map { c in
            (title: "system \(GoldenFile.title(webSearch: c.webSearch, buildAvailable: c.buildAvailable))",
             body: AgentPrefix.current(webSearch: c.webSearch, buildAvailable: c.buildAvailable).system)
        }
        parts.append((title: "seed", body: AgentRunner.seed("A tip calculator that splits the bill.",
                                                             files: ["App.swift", "ContentView.swift"],
                                                             approvedDomains: ["api.example.com"])))
        parts.append((title: "noImagesLine", body: AgentRunner.noImagesLine))
        try GoldenFile.check(GoldenFile.sections(parts), against: "prompt-golden.txt")
    }
}
