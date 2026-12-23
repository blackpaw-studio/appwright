import Foundation

/// The project's `App.entitlements` as the settings screen edits it.
public struct EntitlementsDocument: ProjectRootDocument {
    /// Whether the settings screen offers entitlements. Off until an export signed by a sideloading store is shown to keep
    /// them on a device (#7, step 1 of the plan). The screen is about Info.plist alone while this is false.
    public static let isOfferedInSettings = false

    public static let file = ProjectRootFile.entitlements
    public let values: [String: Any]

    public init(values: [String: Any]) { self.values = values }
    public init(parsing data: Data) throws { self.init(values: try EntitlementsPolicy.parse(data)) }

    private static let gameCenterKey = "com.apple.developer.game-center"
    private static let appGroupsKey = "com.apple.security.application-groups"

    /// Only a real Boolean counts: an export leaves a number out.
    public var hasGameCenter: Bool {
        guard let value = values[Self.gameCenterKey] else { return false }
        return CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID() && value as? Bool == true
    }

    public func settingGameCenter(_ isOn: Bool) -> Self { setting(Self.gameCenterKey, to: isOn ? true : nil) }

    public var appGroups: [String] { values[Self.appGroupsKey] as? [String] ?? [] }

    /// Checks the groups the file doesn't have yet and drops repeats. An empty list removes the key.
    public func settingAppGroups(_ groups: [String]) throws(ProjectRootEditError) -> Self {
        let present = Set(appGroups)
        guard groups.allSatisfy({ present.contains($0) || Self.isValidAppGroup($0) }) else { throw .invalidAppGroup }
        let unique = groups.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return setting(Self.appGroupsKey, to: unique.isEmpty ? nil : unique)
    }

    private static func isValidAppGroup(_ group: String) -> Bool {
        group.wholeMatch(of: #/group(\.[A-Za-z0-9\-]+)+/#) != nil
    }
}
