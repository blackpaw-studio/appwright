import Foundation
import os

/// Remembers that a preview build took the host down. The compiler runs in-process, so a file is kept while preview
/// builds run: one found at launch means the last process died during one, and previews start paused until Resume.
///
/// Create one per process, at launch, and share it between drivers. Created later, it would take a build still
/// running in this process for a crash.
@MainActor
public final class PreviewCrashMarker {
    /// The last process died during a preview build and the user hasn't resumed previews since.
    public private(set) var needsResume: Bool

    private let file: URL
    /// More than one when a project closes mid-build and another one's build is turned away as busy.
    private var unfinishedBuilds = 0
    private static let log = Logger(subsystem: "studio.blackpaw.appwright", category: "preview-crash-marker")

    public init(file: URL) {
        self.file = file
        needsResume = FileManager.default.fileExists(atPath: file.path)
    }

    /// Pair every call that didn't throw with one `buildEnded`.
    func buildStarted() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: file)
        unfinishedBuilds += 1
    }

    func buildEnded() {
        unfinishedBuilds -= 1
        removeIfUnneeded()
    }

    /// The user wants previews again, knowing the last one crashed.
    func resumed() {
        needsResume = false
        removeIfUnneeded()
    }

    private func removeIfUnneeded() {
        guard unfinishedBuilds == 0, !needsResume, FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            try FileManager.default.removeItem(at: file)
        } catch {
            // Harmless: the next launch starts with previews paused.
            Self.log.error("couldn't remove the marker: \(error.localizedDescription, privacy: .public)")
        }
    }
}
