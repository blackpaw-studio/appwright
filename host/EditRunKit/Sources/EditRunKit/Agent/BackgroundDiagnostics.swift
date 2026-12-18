import Foundation

/// Identifier naming for continued-processing tasks. The system wants a task identifier to be a child of the app's
/// own bundle ID, and a re-signed install (SideStore and AltStore append the team ID) has a different bundle ID than the build,
/// so the prefix comes from the running bundle.
public enum BackgroundIdentifiers {
    /// `identity.backgroundTaskFallbackPrefix` only when the bundle ID is unknown.
    public static func prefix(bundleID: String?, identity: AgentIdentity = AgentIdentity()) -> String {
        guard let id = bundleID?.trimmingCharacters(in: .whitespaces), !id.isEmpty else { return identity.backgroundTaskFallbackPrefix }
        return "\(id).agent."
    }
}

/// The log line for a background request the system didn't take, with what a device run needs to tell why.
public enum BackgroundDiagnostics {
    /// Opens every refusal line, so a device log search finds them.
    public static let backgroundUnavailableNote = "Background not available"

    public static func refusalLine(error: any Error, identifier: String, bundleID: String?, isForeground: Bool) -> String {
        line(detail: describe(error), identifier: identifier, bundleID: bundleID, isForeground: isForeground)
    }

    public static func line(detail: String, identifier: String, bundleID: String?, isForeground: Bool) -> String {
        "\(backgroundUnavailableNote): \(detail) [id=\(identifier) bundle=\(bundleID ?? "nil") "
            + "state=\(isForeground ? "foreground" : "background")]"
    }

    static func describe(_ error: any Error) -> String {
        if !(type(of: error) is NSError.Type), let described = error as? any CustomStringConvertible { return described.description }
        let ns = error as NSError
        return "\(ns.domain) \(ns.code): \(ns.localizedDescription)"
    }
}
