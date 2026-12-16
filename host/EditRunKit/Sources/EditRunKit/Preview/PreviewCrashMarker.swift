import Foundation
import os

/// Remembers that a preview build took the host down. The compiler runs in-process, so a file is kept while preview
/// builds run: one found at launch means the last process died during one, and previews start paused until Resume.
///
/// Create one per process, at launch, and share it between drivers. Created later, it would take a build still
/// running in this process for a crash.
///
/// Away from the foreground there is no file: iOS kills background apps and people swipe them away, which isn't a crash.
/// The cost is that a compiler crash in the background goes unnoticed.
@MainActor
public final class PreviewCrashMarker {
    /// The last process died during a preview build and the user hasn't resumed previews since.
    public private(set) var needsResume: Bool

    private let file: URL
    /// More than one when a project closes mid-build and another one's build is turned away as busy.
    private var unfinishedBuilds = 0
    private var isInBackground: Bool
    private static let log = Logger(subsystem: "studio.blackpaw.appwright", category: "preview-crash-marker")

    /// Pass `isInBackground` when the process was launched into the background.
    public init(file: URL, isInBackground: Bool = false) {
        self.file = file
        self.isInBackground = isInBackground
        needsResume = FileManager.default.fileExists(atPath: file.path)
    }

    /// Pair every call that didn't throw with one `buildEnded`.
    func buildStarted() throws {
        if !isInBackground { try write() }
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

    /// Call synchronously from the notification, since iOS may suspend the app right after it. Also call it when the app
    /// is about to terminate: swiping away the frontmost app needn't put it in the background first.
    public func hostDidEnterBackground() {
        isInBackground = true
        removeIfUnneeded()
    }

    /// Marks a build that is still running again.
    public func hostWillEnterForeground() {
        isInBackground = false
        guard unfinishedBuilds > 0 else { return }
        do {
            try write()
        } catch {
            // The build is already running; only a crash during the rest of it would go unnoticed.
            Self.log.error("couldn't restore the marker: \(error.localizedDescription, privacy: .public)")
        }
    }

    private var isNeeded: Bool { needsResume || (unfinishedBuilds > 0 && !isInBackground) }

    private func write() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: file)
    }

    private func removeIfUnneeded() {
        guard !isNeeded, FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            try FileManager.default.removeItem(at: file)
        } catch {
            // Harmless: the next launch starts with previews paused.
            Self.log.error("couldn't remove the marker: \(error.localizedDescription, privacy: .public)")
        }
    }
}
