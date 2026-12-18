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
    /// `host/`, for the two literals that live where this module can't call them.
    private static let hostDir = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    @Test func agentLinksUseTheAppwrightSchemeAndAgentHost() throws {
        #expect(AgentDeepLink.scheme == AppwrightIdentityPins.linkScheme)
        #expect(AgentDeepLink.host == AppwrightIdentityPins.linkHost)
        let id = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        #expect(AgentDeepLink.url(projectID: id).absoluteString == "appwright://agent/00000000-0000-0000-0000-000000000001")
    }

    @Test func backgroundTasksFallBackToTheAppwrightPrefix() {
        #expect(BackgroundIdentifiers.fallbackPrefix == AppwrightIdentityPins.backgroundTaskFallbackPrefix)
        #expect(BackgroundIdentifiers.prefix(bundleID: nil) == AppwrightIdentityPins.backgroundTaskFallbackPrefix)
    }

    @Test func theBackgroundNoteNamesAppwright() {
        #expect(AgentBackgroundNote.text(for: .registrationRefused) == AppwrightIdentityPins.backgroundNote)
    }

    @Test func assetDownloadsIdentifyAsAppwright() {
        #expect(URLSessionAssetFetcher.userAgent == AppwrightIdentityPins.webUserAgent)
    }

    /// The logger is private to the context guard, so its source is the pin until S3 builds it from the identity.
    @Test func theContextGuardLogsUnderTheAppwrightSubsystem() throws {
        let source = try String(contentsOf: Self.hostDir.appendingPathComponent(
            "EditRunKit/Sources/EditRunKit/Agent/AgentRunner+ContextGuard.swift"), encoding: .utf8)
        #expect(source.contains("Logger(subsystem: \"\(AppwrightIdentityPins.logSubsystem)\", category: \"context-guard\")"))
    }

    /// The app's Keychain stores aren't visible to this module; their source is the pin until S3 derives them.
    @Test func theAppsKeychainServicesAreTheSevenPinned() throws {
        let source = try String(contentsOf: Self.hostDir.appendingPathComponent("Sources/Agent/KeychainKeyStore.swift"), encoding: .utf8)
        let services = source.matches(of: #/service: "([^"]+)"/#).map { String($0.output.1) }
        #expect(services.sorted() == AppwrightIdentityPins.keychainServices.values.sorted())
    }
}
