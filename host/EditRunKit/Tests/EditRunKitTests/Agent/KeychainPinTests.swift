import Testing
import Foundation
import AgentKit

/// The app's Keychain services, pinned: a changed service loses the keys earlier builds saved. AgentKit's
/// `AgentIdentityTests` checks that `AgentIdentity()` turns these names into exactly these services.
@Suite struct KeychainPinTests {
    static let keychainServices: [String: String] = [
        "anthropic": "studio.blackpaw.appwright.anthropic",
        "brave-search": "studio.blackpaw.appwright.brave-search",
        "openai": "studio.blackpaw.appwright.openai",
        "deepseek": "studio.blackpaw.appwright.deepseek",
        "openrouter": "studio.blackpaw.appwright.openrouter",
        "github": "studio.blackpaw.appwright.github",
        "custom": "studio.blackpaw.appwright.custom",
    ]

    /// `host/`, for the app's Keychain stores, which this package can't call.
    private static let hostDir = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// The app's Keychain stores derive their services from `AgentIdentity()` (whose output `AgentIdentityTests`
    /// checks against all 7 pins). The app has no unit-test target, so its source is the check that it asks for the
    /// 7 pinned names and nothing else: a misspelt name would lose the keys earlier builds saved.
    @Test func theAppsKeychainStoresAskForTheSevenPinnedNames() throws {
        let source = try String(contentsOf: Self.hostDir.appendingPathComponent("Sources/Agent/KeychainKeyStore.swift"), encoding: .utf8)
        let names = source.matches(of: #/service: identity\.keychainService\("([^"]+)"\)/#).map { String($0.output.1) }
        #expect(names.sorted() == Self.keychainServices.keys.sorted())
        #expect(!source.contains("service: \""), "a literal service bypasses the identity")
    }

    @Test func theServicesAreAppwrightsIdentityApplied() {
        for (name, service) in Self.keychainServices { #expect(AgentIdentity().keychainService(name) == service) }
    }
}
