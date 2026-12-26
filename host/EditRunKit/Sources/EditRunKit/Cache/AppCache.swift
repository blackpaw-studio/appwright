import Foundation

public struct CacheClearResult: Equatable, Sendable {
    /// Bytes actually removed.
    public let freed: Int64
    /// False when something couldn't be removed.
    public let isComplete: Bool
    public init(freed: Int64, isComplete: Bool) { self.freed = freed; self.isComplete = isComplete }
}

/// The folders in Caches that Appwright can rebuild or download again. Anything else there is left alone, and no
/// symlink is followed.
///
/// Package downloads don't take the build lock, so what `PackageSourceStore` is still writing stays: the archives in
/// `Packages/.tmp` and the `<owner>/<repo>/.<tag>.tmp-<id>` folders being unpacked. Ones older than this launch were
/// abandoned and go too.
public struct AppCache: Sendable {
    private static let folders: Set<String> = ["Build", "Packages", "WebPages", "AppleDocs"]
    private static let packageBuilds = "PackageBuilds-"
    private static let folderPrefixes = ["ModuleCache-", packageBuilds]
    private static let packages = "Packages"
    private static let downloads = ".tmp"
    /// What `PackageSourceStore` writes last in a release, and reads as "complete".
    private static let marker = ".complete"

    private let caches: URL
    private let launchedAt: Date
    private let files: any CacheFiles

    public init(caches: URL, launchedAt: Date, files: any CacheFiles = LiveCacheFiles()) {
        self.caches = caches
        self.launchedAt = launchedAt
        self.files = files
    }

    public func size() -> Int64 {
        removable().reduce(0) { $0 + size(of: $1) }
    }

    public func clear() -> CacheClearResult {
        let results = removable().map(remove)
        prunePackageFolders()
        prunePackageBuildFolders()
        return CacheClearResult(freed: results.reduce(0) { $0 + $1.freed }, isComplete: results.allSatisfy(\.isComplete))
    }

    private func remove(_ url: URL) -> CacheClearResult {
        let before = size(of: url)
        // The marker goes first, so a release half removed (the app killed, say) is never taken for a whole one.
        let marker = url.appendingPathComponent(Self.marker)
        if isFolder(url), files.info(of: marker) != nil {
            do { try files.remove(marker) } catch { return CacheClearResult(freed: 0, isComplete: false) }
        }
        do {
            try files.remove(url)
            return CacheClearResult(freed: before, isComplete: true)
        } catch {
            // Gone anyway (another writer removed it) is not a failure; a half-removed folder is.
            let isGone = files.info(of: url) == nil
            return CacheClearResult(freed: max(0, before - size(of: url)), isComplete: isGone)
        }
    }

    private func size(of url: URL) -> Int64 {
        guard let info = files.info(of: url) else { return 0 }
        switch info.kind {
        case .file: return info.size
        case .link: return 0
        case .directory: return files.contents(of: url).reduce(0) { $0 + size(of: $1) }
        }
    }

    /// What one clear removes, each as a whole. Releases and package modules are removed one by one, so each loses its
    /// marker first.
    private func removable() -> [URL] {
        files.contents(of: caches).flatMap { url -> [URL] in
            let name = url.lastPathComponent
            guard Self.folders.contains(name) || Self.folderPrefixes.contains(where: name.hasPrefix),
                  let kind = files.info(of: url)?.kind, kind != .link else { return [] }
            guard kind == .directory else { return [url] }
            if name == Self.packages { return removablePackages(in: url) }
            return name.hasPrefix(Self.packageBuilds) ? files.contents(of: url) : [url]
        }
    }

    /// Nothing removed as a whole here can hold a download in progress.
    private func removablePackages(in root: URL) -> [URL] {
        files.contents(of: root).flatMap { owner -> [URL] in
            guard isFolder(owner) else { return [owner] }
            if owner.lastPathComponent == Self.downloads { return files.contents(of: owner).filter(isAbandoned) }
            return files.contents(of: owner).flatMap { repo -> [URL] in
                guard isFolder(repo) else { return [repo] }
                return files.contents(of: repo).filter { entry in
                    let name = entry.lastPathComponent
                    return !(name.hasPrefix(".") && name.contains(".tmp-")) || isAbandoned(entry)
                }
            }
        }
    }

    /// `rmdir` can't take anything with it, so a download that has just started here is safe.
    private func prunePackageFolders() {
        let root = caches.appendingPathComponent(Self.packages)
        guard isFolder(root) else { return }
        for owner in files.contents(of: root) where isFolder(owner) && owner.lastPathComponent != Self.downloads {
            files.contents(of: owner).filter(isFolder).forEach(files.removeEmptyDirectory)
            files.removeEmptyDirectory(owner)
        }
        files.removeEmptyDirectory(root)
    }

    private func prunePackageBuildFolders() {
        for url in files.contents(of: caches) where url.lastPathComponent.hasPrefix(Self.packageBuilds) && isFolder(url) {
            files.removeEmptyDirectory(url)
        }
    }

    private func isFolder(_ url: URL) -> Bool { files.info(of: url)?.kind == .directory }

    private func isAbandoned(_ url: URL) -> Bool {
        (files.info(of: url)?.created).map { $0 < launchedAt } ?? false
    }
}
