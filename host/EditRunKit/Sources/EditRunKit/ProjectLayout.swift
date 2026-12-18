import Foundation

/// Where a project keeps what only a tests or preview build compiles. `BuildMode` forwards to these.
public enum ProjectLayout {
    /// The project's tests folder; its Swift files join only a tests build.
    public static let testsFolder = "Tests"
    /// The `main` a tests build adds; no project file may take its name.
    public static let testMainFileName = "__AppwrightTestMain.swift"
    /// The `main` a preview build adds.
    public static let previewMainFileName = "__AppwrightPreviewMain.swift"
}
