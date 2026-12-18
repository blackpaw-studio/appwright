import Testing
@testable import EditRunKit

@Suite struct AgentIdentityTests {
    @Test func theDefaultIsAppwrightsIdentity() {
        let identity = AgentIdentity()
        #expect(identity.appName == AppwrightIdentityPins.appName)
        #expect(identity.linkScheme == AppwrightIdentityPins.linkScheme)
        #expect(identity.linkHost == AppwrightIdentityPins.linkHost)
        #expect(identity.backgroundTaskFallbackPrefix == AppwrightIdentityPins.backgroundTaskFallbackPrefix)
        #expect(identity.logSubsystem == AppwrightIdentityPins.logSubsystem)
        #expect(identity.webUserAgent == AppwrightIdentityPins.webUserAgent)
        #expect(identity.keychainServicePrefix == AppwrightIdentityPins.keychainServicePrefix)
    }

    @Test(arguments: AppwrightIdentityPins.keychainServices.sorted { $0.key < $1.key })
    func theDefaultReproducesEveryKeychainService(name: String, service: String) {
        #expect(AgentIdentity().keychainService(name) == service)
    }

    @Test func anotherAppGetsItsOwnKeychainServices() {
        let identity = AgentIdentity(appName: "Other", keychainServicePrefix: "com.example.other")
        #expect(identity.keychainService("anthropic") == "com.example.other.anthropic")
        #expect(identity.appName == "Other")
        #expect(identity.linkScheme == AppwrightIdentityPins.linkScheme, "fields left out keep Appwright's defaults")
    }
}
