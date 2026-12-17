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
