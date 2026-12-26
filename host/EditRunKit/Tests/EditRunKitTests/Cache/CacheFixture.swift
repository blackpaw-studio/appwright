import Foundation
@testable import EditRunKit

/// A temporary Caches folder, removed when the test lets go of it.
final class CacheFixture {
    let root: URL
    var caches: URL { root.appendingPathComponent("Caches") }

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Caches"), withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    func file(_ path: String, bytes: Int = 10, in base: URL? = nil) throws -> URL {
        let url = (base ?? caches).appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: url)
        return url
    }

    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: caches.appendingPathComponent(path).path) }

    /// As if the app launched before anything in the folder was made.
    func cache(launchedAt: Date = .distantPast, files: any CacheFiles = LiveCacheFiles()) -> AppCache {
        AppCache(caches: caches, launchedAt: launchedAt, files: files)
    }
}

/// The real file system, except that anything named `stuck` can't be removed, so its folder is only partly removed.
struct StuckCacheFiles: CacheFiles {
    let live = LiveCacheFiles()
    struct Refused: Error {}

    func contents(of directory: URL) -> [URL] { live.contents(of: directory) }
    func info(of url: URL) -> CacheFileInfo? { live.info(of: url) }
    func removeEmptyDirectory(_ url: URL) { live.removeEmptyDirectory(url) }

    func remove(_ url: URL) throws {
        if url.lastPathComponent == "stuck" { throw Refused() }
        guard live.info(of: url)?.kind == .directory else { return try live.remove(url) }
        var refused = false
        for child in live.contents(of: url) {
            do { try remove(child) } catch { refused = true }
        }
        if refused { throw Refused() }
        try live.remove(url)
    }
}

/// Fails to remove anything named `refused`, and removes nothing of it.
struct RefusingCacheFiles: CacheFiles {
    let refused: String
    private let live = LiveCacheFiles()
    struct Refused: Error {}

    init(refused: String) { self.refused = refused }
    func contents(of directory: URL) -> [URL] { live.contents(of: directory) }
    func info(of url: URL) -> CacheFileInfo? { live.info(of: url) }
    func removeEmptyDirectory(_ url: URL) { live.removeEmptyDirectory(url) }

    func remove(_ url: URL) throws {
        if url.lastPathComponent == refused { throw Refused() }
        try live.remove(url)
    }
}
