import Testing
import AgentKit
@testable import EditRunKit

@Suite struct AppwrightPromptTests {
    private func paragraph(editsEntitlements: Bool) -> String {
        let prompt = AppwrightPrompt.system(webSearch: false, editsEntitlements: editsEntitlements)
        let base = AgentPrompt.system(webSearch: false)
        #expect(prompt.hasPrefix(base + "\n\n"))
        return String(prompt.dropFirst(base.count + 2))
    }

    @Test(arguments: [false, true]) func namesTheFilesAndEveryProtectedKey(editsEntitlements: Bool) {
        let text = paragraph(editsEntitlements: editsEntitlements)
        for name in ["Info.plist", "AppIcon.png", "set_app_icon", "UISupportedExternalAccessoryProtocols"] {
            #expect(text.contains(name), "\(name)")
        }
        for key in InfoPlistMerge.protectedKeys.keys { #expect(text.contains(key), "\(key)") }
        // Its device test is pending, so nothing says the framework works; no vendor's protocol is named.
        #expect(!text.contains("ExternalAccessory framework"))
        #expect(!text.lowercased().contains("com.obdlink"))
    }

    @Test func entitlementsAreLeftOutUntilTheyShip() {
        let text = paragraph(editsEntitlements: false)
        #expect(!text.contains("App.entitlements") && !text.lowercased().contains("entitlement"))
        #expect(paragraph(editsEntitlements: true).contains("App.entitlements"))
        #expect(AppwrightPrompt.system(webSearch: false) == AppwrightPrompt.system(webSearch: false, editsEntitlements: false))
    }

    @Test func theConfigBuildsTheSamePromptAndKeepsTheOtherDefaults() {
        let build = AgentPrompt.BuildContext(minOS: "26.0")
        let config = AppwrightPrompt.config
        #expect(config.system(true, build) == AppwrightPrompt.system(webSearch: true, build: build))
        #expect(config.seedLead == AgentPromptConfig().seedLead)
    }

    /// The eval's runner takes AgentKit's default prompt and has no way to replace it, so its backend adds the paragraph.
    @Test func theEvalBackendSendsTheSamePrompt() async throws {
        let turn = AgentTurn(content: [.text("Done.")], stopReason: .endTurn, usage: TokenUsage(), servedModel: "claude-opus-5-5")
        let spy = ScriptedBackend([.turn(turn), .turn(turn)])
        let backend = AppwrightPrompt.evalBackend(spy)
        let system = AgentPrompt.system(webSearch: false)
        _ = try await backend.turn(system: system, messages: [], tools: [], onDelta: { _ in })
        _ = try await backend.turn(system: system, messages: [], tools: [], dropMismatchedThinking: true, onDelta: { _ in })
        #expect(spy.requests.map(\.system) == Array(repeating: AppwrightPrompt.system(webSearch: false), count: 2))
    }
}
