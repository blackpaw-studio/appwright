import Foundation

/// The names an app gives the agent: what it calls itself, its link scheme, log subsystem, web User-Agent and Keychain
/// service names. Each app sets its own before the agent runs; the defaults are Appwright's, unchanged.
/// No email address belongs in any field.
public struct AgentIdentity: Sendable, Equatable {
    /// The app's name as the agent's own text uses it ("Keep Appwright open…").
    public var appName: String
    /// `<linkScheme>://<linkHost>/<projectID>` opens a project's agent sheet.
    public var linkScheme: String
    public var linkHost: String
    /// Used only when the running bundle ID is unknown; the runtime still derives the prefix from the bundle ID.
    public var backgroundTaskFallbackPrefix: String
    public var logSubsystem: String
    /// Sent on the agent's own web requests (asset downloads, page reads).
    public var webUserAgent: String
    public var keychainServicePrefix: String

    public init(appName: String = "Appwright",
                linkScheme: String = "appwright",
                linkHost: String = "agent",
                backgroundTaskFallbackPrefix: String = "studio.blackpaw.appwright.agent.",
                logSubsystem: String = "studio.blackpaw.appwright",
                webUserAgent: String = "Appwright/1 (+https://github.com/blackpaw-studio/appwright)",
                keychainServicePrefix: String = "studio.blackpaw.appwright") {
        self.appName = appName
        self.linkScheme = linkScheme
        self.linkHost = linkHost
        self.backgroundTaskFallbackPrefix = backgroundTaskFallbackPrefix
        self.logSubsystem = logSubsystem
        self.webUserAgent = webUserAgent
        self.keychainServicePrefix = keychainServicePrefix
    }

    /// The Keychain service for one stored secret, such as `anthropic` or `github`: `<keychainServicePrefix>.<name>`.
    public func keychainService(_ name: String) -> String { "\(keychainServicePrefix).\(name)" }
}
