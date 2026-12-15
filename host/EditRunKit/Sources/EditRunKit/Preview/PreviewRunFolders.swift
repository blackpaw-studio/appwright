import Foundation

/// Names preview run folders and picks which old ones to delete. Previews build on every edit, so they'd fill the
/// runs folder; the newest few stay for the log, and the one still on screen always stays.
public enum PreviewRunFolders {
    public static let keepCount = 3
    static let marker = "-preview-b"

    /// `<stamp>-<module>-b<N>`, with `-preview` before the build number for a preview.
    public static func name(stamp: String, module: String, buildNumber: Int, isPreview: Bool) -> String {
        "\(stamp)-\(module)\(isPreview ? "-preview" : "")-b\(buildNumber)"
    }

    public static func isPreview(_ folderName: String) -> Bool { folderName.contains(marker) }

    /// The preview folders (oldest first; stamps sort by time) to delete: all but the newest `keepCount`, and never `live`.
    /// App and tests folders aren't touched.
    public static func toDelete(_ folderNames: [String], live: String?) -> [String] {
        let previews = folderNames.filter(isPreview).filter { $0 != live }.sorted()
        return Array(previews.dropLast(keepCount))
    }
}
