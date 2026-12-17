import Foundation

/// The value each Project Settings row shows, so a setting can be checked without opening it.
public enum ProjectSettingsSummary {
    /// "None" for zero so an empty list reads as a state, not a missing value.
    public static func count(_ n: Int) -> String { n <= 0 ? "None" : "\(n)" }

    /// The SDK a project builds against, e.g. "iOS 26.2". Empty until a version is known, so the row doesn't show a bare "iOS".
    public static func sdk(_ version: String) -> String {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "" : "iOS " + trimmed
    }
}

/// What Project Settings can change that invalidates a build. Compared before and after the sheet, so closing it without
/// changing anything leaves the source alone.
public struct ProjectSettingsSnapshot: Equatable, Sendable {
    public let build: BuildSettings
    public let packages: [InstalledPackage]

    public init(build: BuildSettings, packages: [InstalledPackage]) {
        self.build = build; self.packages = packages
    }
}
