import Testing
import Foundation
@testable import EditRunKit

/// Appwright's identity strings as of the AgentKit split. `AgentIdentity()`'s defaults must reproduce them exactly:
/// a changed Keychain service loses saved keys, and a changed link scheme breaks notification and widget links.
enum AppwrightIdentityPins {
    static let appName = "Appwright"
    static let linkScheme = "appwright"
    static let linkHost = "agent"
    static let backgroundTaskFallbackPrefix = "studio.blackpaw.appwright.agent."
    static let backgroundNote = "Background runs aren't available with this install. Keep Appwright open while the agent works."
    static let logSubsystem = "studio.blackpaw.appwright"
    static let webUserAgent = "Appwright/1 (+https://github.com/blackpaw-studio/appwright)"
    static let keychainServicePrefix = "studio.blackpaw.appwright"
    /// The app's `KeychainKeyStore` services, by the name `AgentIdentity.keychainService(_:)` takes.
    static let keychainServices: [String: String] = [
        "anthropic": "studio.blackpaw.appwright.anthropic",
        "brave-search": "studio.blackpaw.appwright.brave-search",
        "openai": "studio.blackpaw.appwright.openai",
        "deepseek": "studio.blackpaw.appwright.deepseek",
        "openrouter": "studio.blackpaw.appwright.openrouter",
        "github": "studio.blackpaw.appwright.github",
        "custom": "studio.blackpaw.appwright.custom",
    ]
}

@Suite struct AgentIdentityPinTests {
    /// `host/`, for the app's Keychain stores, which this module can't call.
    private static let hostDir = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    @Test func agentLinksUseTheAppwrightSchemeAndAgentHost() throws {
        let id = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        #expect(AgentDeepLink.url(projectID: id).absoluteString == "appwright://agent/00000000-0000-0000-0000-000000000001")
    }

    @Test func backgroundTasksFallBackToTheAppwrightPrefix() {
        #expect(BackgroundIdentifiers.prefix(bundleID: nil) == AppwrightIdentityPins.backgroundTaskFallbackPrefix)
    }

    @Test func theBackgroundNoteNamesAppwright() {
        #expect(AgentBackgroundNote.text(for: .registrationRefused) == AppwrightIdentityPins.backgroundNote)
    }

    @Test func assetDownloadsIdentifyAsAppwright() {
        let request = URLSessionAssetFetcher.makeRequest(URL(string: "https://example.com/a.png")!)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == AppwrightIdentityPins.webUserAgent)
    }

    @MainActor @Test func theContextGuardLogsUnderTheAppwrightSubsystem() throws {
        let store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("Pin-\(UUID().uuidString)"))
        let project = try store.create(name: "T")
        let executor = ProjectToolExecutor(store: store, projectID: project.id, builder: PinBuilder(), isKnownSymbol: { _ in true })
        let runner = AgentRunner(backend: ScriptedBackend([]), executor: executor, model: .opus)
        #expect(runner.identity.logSubsystem == AppwrightIdentityPins.logSubsystem)
        #expect(AgentRunner.guardLogCategory == "context-guard")
    }

    /// The app's Keychain stores derive their services from `AgentIdentity()` (whose output `AgentIdentityTests`
    /// checks against all 7 pins). The app has no unit-test target, so its source is the check that it asks for the
    /// 7 pinned names and nothing else: a misspelt name would lose the keys earlier builds saved.
    @Test func theAppsKeychainStoresAskForTheSevenPinnedNames() throws {
        let source = try String(contentsOf: Self.hostDir.appendingPathComponent("Sources/Agent/KeychainKeyStore.swift"), encoding: .utf8)
        let names = source.matches(of: #/service: identity\.keychainService\("([^"]+)"\)/#).map { String($0.output.1) }
        #expect(names.sorted() == AppwrightIdentityPins.keychainServices.keys.sorted())
        #expect(!source.contains("service: \""), "a literal service bypasses the identity")
    }
}

private struct PinBuilder: AgentBuilding {
    func build(projectID: UUID) async -> AgentBuildResult { .succeeded }
}
