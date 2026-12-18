import Foundation

/// `<scheme>://<host>/<projectID>` (`appwright://agent/<projectID>` by default): opens a project's agent sheet. The
/// scheme and host come from the app's `AgentIdentity`. Everything else returns nil so it can fall through to the
/// runtime's own URL handling.
public enum AgentDeepLink {
    public static func url(projectID: UUID, identity: AgentIdentity = AgentIdentity()) -> URL {
        var parts = URLComponents()
        parts.scheme = identity.linkScheme; parts.host = identity.linkHost; parts.path = "/" + projectID.uuidString
        return parts.url!
    }

    public static func projectID(from url: URL, identity: AgentIdentity = AgentIdentity()) -> UUID? {
        guard url.scheme?.lowercased() == identity.linkScheme.lowercased(),
              url.host()?.lowercased() == identity.linkHost.lowercased() else { return nil }
        let components = url.pathComponents.filter { $0 != "/" }
        guard components.count == 1, url.pathComponents.first == "/" else { return nil }
        return UUID(uuidString: components[0])
    }
}
