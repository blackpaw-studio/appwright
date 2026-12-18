import Testing
@testable import EditRunKit

@Suite struct AgentPromptConfigTests {
    private static func golden() throws -> [String: String] { GoldenFile.sections(of: try GoldenFile.read("prompt-golden.txt")) }

    @Test func theDefaultReproducesAppwrightsSystemPromptForEveryCombination() throws {
        let golden = try Self.golden()
        let config = AgentPromptConfig()
        for c in GoldenFile.combinations {
            let system = config.system(c.webSearch, .unspecified) + (c.buildAvailable ? "" : config.buildUnavailableNote)
            let title = "system \(GoldenFile.title(webSearch: c.webSearch, buildAvailable: c.buildAvailable))"
            #expect(system == (try #require(golden[title])), "\(title)")
        }
    }

    @Test func theDefaultNoImagesLineIsAppwrights() throws {
        #expect(AgentPromptConfig().noImagesLine == (try #require(try Self.golden()["noImagesLine"])))
    }

    @Test func theDefaultSeedLeadOpensAppwrightsSeed() throws {
        let seed = try #require(try Self.golden()["seed"])
        #expect(AgentPromptConfig().seedLead == "Build this iOS app:")
        #expect(seed.hasPrefix(AgentPromptConfig().seedLead + "\n\n"))
    }

    @Test func anotherAppSuppliesItsOwnPrompt() {
        let config = AgentPromptConfig(system: { webSearch, _ in webSearch ? "web" : "plain" },
                                       buildUnavailableNote: "no sdk", noImagesLine: "no images", seedLead: "Change this app:")
        #expect(config.system(true, .unspecified) == "web")
        #expect(config.system(false, .unspecified) == "plain")
        #expect(config.buildUnavailableNote == "no sdk")
        #expect(config.noImagesLine == "no images")
        #expect(config.seedLead == "Change this app:")
    }
}
