import Testing
import Foundation
import AgentKit
@testable import EditRunKit

private let other = AgentIdentity(appName: "Other", linkScheme: "other", linkHost: "chat")
private let projectID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

/// Run links share the agent links' scheme, so another app's identity reaches them too.
@Suite struct RunLinkIdentityTests {
    @Test func runLinksUseTheIdentitysScheme() {
        let url = RunLink.url(projectID: projectID, identity: other)
        #expect(url.absoluteString == "other://run/\(projectID.uuidString)")
        #expect(RunLink.projectID(from: url, identity: other) == projectID)
        #expect(RunLink.projectID(from: RunLink.url(projectID: projectID), identity: other) == nil)
    }
}
